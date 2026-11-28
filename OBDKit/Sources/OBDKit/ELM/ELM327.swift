import Foundation

/// OBD protocol selection (`ATSP`). The 2003 RSX is K-line: ISO 14230 (KWP2000)
/// or ISO 9141-2. Automatic is the safe default; pin it once the first log shows which one.
public enum OBDProtocol: String, Sendable, CaseIterable, Codable {
    case automatic = "0"
    case iso9141 = "3"
    case kwp5Baud = "4"
    case kwpFast = "5"

    public var displayName: String {
        switch self {
        case .automatic: return "Automatic"
        case .iso9141: return "ISO 9141-2"
        case .kwp5Baud: return "ISO 14230 (5-baud init)"
        case .kwpFast: return "ISO 14230 (fast init)"
        }
    }

    /// ISO 9141-2 or ISO 14230 (KWP2000), from an `ATDPN` reply ("3", "A4", "5").
    public static func isKLine(dpn: String) -> Bool {
        ["3", "4", "5"].contains(dpn.uppercased().replacingOccurrences(of: "A", with: ""))
    }

    /// Short label for the status strip, from an `ATDPN` reply such as "A5" or "5".
    public static func shortName(fromDPN dpn: String) -> String {
        switch dpn.uppercased().replacingOccurrences(of: "A", with: "") {
        case "3": return "ISO 9141"
        case "4", "5": return "ISO 14230"
        case "6", "7", "8", "9": return "ISO 15765 (CAN)"
        case "1", "2": return "J1850"
        default: return "OBD-II"
        }
    }
}

public struct AdapterInfo: Sendable, Equatable {
    /// `ATI` reply, e.g. "ELM327 v1.4b" (OBDLink adapters report an ELM version too).
    public var elmVersion: String
    /// `STDI` reply on STN-based adapters (OBDLink CX), nil on plain ELM327 clones.
    public var stnDevice: String?
    public var isSTN: Bool { stnDevice != nil }
}

/// The ELM327/STN command layer. Serializes commands, waits for the `>` prompt,
/// logs every raw exchange, and enforces the read-only ``CommandPolicy``.
public actor ELM327 {
    /// Timeouts. K-line bus init can take several seconds on the first request.
    public struct Timeouts: Sendable {
        public var reset: Duration = .seconds(3)
        public var command: Duration = .seconds(2)
        public var busInit: Duration = .seconds(12)
        public var clearCodes: Duration = .seconds(6)
        /// Quiet time on the bus between the car's reply and the next car request.
        /// K-line ECUs ignore a request that arrives too soon after their last reply
        /// (ISO 9141 P3min is 55 ms). On the RSX, without this every other request
        /// came back NO DATA. AT commands don't touch the bus and skip the wait.
        /// 60 ms measured clean on the RSX; ``ConnectionManager`` widens it if misses come back.
        public var busRequestGap: Duration = .milliseconds(60)
        public init() {}
    }

    public nonisolated let transport: any OBDTransport
    private let logger: RawLogger?
    public var timeouts = Timeouts()

    private var buffer = ""
    private var completed: String?
    private var waiter: (id: Int, continuation: CheckedContinuation<String, Error>)?
    private var nextWaiterID = 0
    private var receiveTask: Task<Void, Never>?
    private var lockHeld = false
    private var lockQueue: [CheckedContinuation<Void, Never>] = []
    /// When the last car request finished (reply or NO DATA), for ``Timeouts/busRequestGap``.
    private var lastBusReply: ContinuousClock.Instant?

    public private(set) var isOpen = false

    public init(transport: any OBDTransport, logger: RawLogger? = nil) {
        self.transport = transport
        self.logger = logger
    }

    public func setTimeouts(_ t: Timeouts) { timeouts = t }
    public func setBusRequestGap(_ gap: Duration) { timeouts.busRequestGap = gap }

    // MARK: Link

    public func open() async throws {
        if isOpen { return }
        let stream = try await transport.open()
        buffer = ""
        completed = nil
        isOpen = true
        await logger?.note("link open: \(transport.displayName)")
        receiveTask = Task { [weak self] in
            for await chunk in stream {
                await self?.ingest(chunk)
            }
            await self?.linkEnded()
        }
    }

    public func close() async {
        receiveTask?.cancel()
        receiveTask = nil
        await transport.close()
        if isOpen { await logger?.note("link closed") }
        isOpen = false
        failWaiter(TransportError.disconnected)
    }

    private func ingest(_ data: Data) {
        buffer += String(decoding: data, as: UTF8.self).replacingOccurrences(of: "\0", with: "")
        while let prompt = buffer.firstIndex(of: ">") {
            let response = String(buffer[..<prompt])
            buffer = String(buffer[buffer.index(after: prompt)...])
            if let w = waiter {
                waiter = nil
                w.continuation.resume(returning: response)
            } else {
                completed = response
            }
        }
    }

    private func linkEnded() async {
        guard isOpen else { return }
        isOpen = false
        await logger?.note("link dropped")
        failWaiter(TransportError.disconnected)
    }

    private func failWaiter(_ error: Error) {
        if let w = waiter {
            waiter = nil
            w.continuation.resume(throwing: error)
        }
    }

    // MARK: Sending

    /// Sends one command and returns the raw reply (without the `>` prompt).
    /// Refuses anything the read-only policy doesn't allow.
    public func send(_ command: String, timeout: Duration? = nil) async throws -> String {
        switch CommandPolicy.evaluate(command) {
        case .allowed: break
        case .requiresClearConfirmation: throw ELMError.commandNotAllowed("clearing codes needs a ClearCodesConfirmation")
        case .refused(let reason): throw ELMError.commandNotAllowed(reason)
        }
        return try await exchange(command, timeout: timeout ?? timeouts.command)
    }

    private func exchange(_ command: String, timeout: Duration) async throws -> String {
        await acquire()
        defer { release() }
        guard isOpen else { throw TransportError.disconnected }

        let usesBus = Self.usesBus(command)
        if usesBus, let last = lastBusReply {
            let ready = last + timeouts.busRequestGap
            if ready > .now { try await Task.sleep(until: ready, clock: .continuous) }
        }
        defer { if usesBus { lastBusReply = .now } }

        completed = nil
        buffer = ""
        await logger?.sent(command)
        do {
            try await transport.write(Data((command + "\r").utf8))
        } catch {
            await logger?.note("write failed: \(error)")
            throw error
        }
        do {
            let raw = try await awaitPrompt(timeout: timeout)
            await logger?.received(raw)
            return raw
        } catch {
            await logger?.note("\(command): \(error)")
            throw error
        }
    }

    /// OBD requests go out on the car's bus; AT/ST commands are answered by the adapter.
    static func usesBus(_ command: String) -> Bool {
        let c = command.uppercased()
        return !c.hasPrefix("AT") && !c.hasPrefix("ST")
    }

    private func awaitPrompt(timeout: Duration) async throws -> String {
        if let response = completed {
            completed = nil
            return response
        }
        nextWaiterID += 1
        let id = nextWaiterID
        let timer = Task { [weak self] in
            try? await Task.sleep(for: timeout)
            guard !Task.isCancelled else { return }
            await self?.expire(id)
        }
        defer { timer.cancel() }
        return try await withCheckedThrowingContinuation { continuation in
            waiter = (id, continuation)
        }
    }

    private func expire(_ id: Int) {
        guard let w = waiter, w.id == id else { return }
        waiter = nil
        w.continuation.resume(throwing: ELMError.timeout)
    }

    private func acquire() async {
        if !lockHeld {
            lockHeld = true
            return
        }
        await withCheckedContinuation { lockQueue.append($0) }
    }

    private func release() {
        if lockQueue.isEmpty {
            lockHeld = false
        } else {
            lockQueue.removeFirst().resume()
        }
    }

    // MARK: High-level commands

    /// Resets and configures the adapter. Does not talk to the car yet;
    /// the first OBD request (usually `0100`) triggers the K-line bus init.
    @discardableResult
    public func initialize(protocol proto: OBDProtocol = .automatic) async throws -> AdapterInfo {
        let reset = try await send("ATZ", timeout: timeouts.reset)
        for setup in ["ATE0", "ATL0", "ATS1", "ATH0", "ATAT1", "ATSP\(proto.rawValue)"] {
            let reply = try await send(setup)
            _ = try ELMParser.lines(from: reply, command: setup)
        }
        var version = (try? ELMParser.lines(from: reset, command: "ATZ").last) ?? nil
        if let ati = try? await send("ATI"), let line = try? ELMParser.lines(from: ati, command: "ATI").first {
            version = line
        }
        var stn: String?
        if let reply = try? await send("STDI"), let line = try? ELMParser.lines(from: reply, command: "STDI").first {
            stn = line
        }
        return AdapterInfo(elmVersion: version ?? "unknown", stnDevice: stn)
    }

    /// Sends an OBD request and returns the matching response frames
    /// (each starting with `service + 0x40`).
    /// - Parameter expectedResponses: appended as the ELM response-count digit, so the
    ///   adapter returns as soon as that many replies arrive instead of waiting out its
    ///   timeout. A large speed-up on K-line.
    public func query(service: UInt8, pid: UInt8? = nil, extra: [UInt8] = [],
                      expectedResponses: Int? = nil, timeout: Duration? = nil) async throws -> [[UInt8]] {
        var bytes = [service]
        if let pid { bytes.append(pid) }
        bytes += extra
        var command = bytes.map { String(format: "%02X", $0) }.joined()
        if let n = expectedResponses, (1...9).contains(n) { command += String(n) }
        let raw = try await send(command, timeout: timeout)
        return try ELMParser.obdFrames(from: raw, command: command, mode: service, pid: pid)
    }

    /// Reads battery voltage measured by the adapter itself (`ATRV`). Costs no K-line bandwidth.
    public func batteryVoltage() async throws -> Double {
        let raw = try await send("ATRV")
        guard let v = ELMParser.voltage(from: raw) else { throw ELMError.malformed(raw) }
        return v
    }

    /// The protocol the adapter settled on, as (`ATDPN`, `ATDP`).
    public func describeProtocol() async -> (number: String?, description: String?) {
        let dpn = try? await send("ATDPN")
        let dp = try? await send("ATDP")
        let number = dpn.flatMap { try? ELMParser.lines(from: $0, command: "ATDPN").first }
        let description = dp.flatMap { try? ELMParser.lines(from: $0, command: "ATDP").first }
        return (number, description)
    }

    /// Clears stored codes and freeze frame and RESETS READINESS MONITORS (service 04).
    /// The only command in the app that changes anything in the car.
    public func clearCodes(_ confirmation: ClearCodesConfirmation) async throws {
        await logger?.note("CLEAR CODES confirmed by user at \(confirmation.confirmedAt)")
        let raw = try await exchange("04", timeout: timeouts.clearCodes)
        _ = try ELMParser.obdFrames(from: raw, command: "04", mode: 0x04)
    }
}
