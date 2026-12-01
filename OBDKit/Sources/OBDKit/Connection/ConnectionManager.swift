import Foundation

public enum ConnectionState: Sendable, Equatable {
    case idle
    /// Opening the link (BLE: scanning for the adapter).
    case searching
    /// Adapter found; resetting it or waking the car's computer (K-line bus init).
    case connecting(step: String)
    /// The adapter works but the car isn't answering (ignition off). Retrying.
    case waitingForECU
    case connected(protocolName: String)
    /// Connected, but no fresh car data for a few seconds.
    case stale(protocolName: String)
    case disconnected(reason: String?)

    public var isLive: Bool {
        if case .connected = self { return true }
        return false
    }
}

public enum OBDEvent: Sendable {
    case state(ConnectionState)
    case adapter(AdapterInfo)
    case supportedPIDs(Set<UInt8>)
    case reading(Reading)
    case batteryVoltage(Double, Date)
    /// A PID that kept returning NO DATA was dropped from polling.
    case pidDropped(UInt8)
    /// Sent about once a second while polling.
    case pollStats(rates: [PollKey: Double], budget: PollBudget)
}

/// Owns the adapter session: connects, initializes, discovers supported PIDs,
/// polls, detects stale data and ignition off, and reconnects.
public actor ConnectionManager {
    public struct Configuration: Sendable {
        public var obdProtocol: OBDProtocol = .automatic
        public var autoReconnect = true
        /// Data older than this is stale (the UI dims it).
        public var staleAfter: TimeInterval = 3
        /// Longest wait between reconnect attempts.
        public var maxReconnectDelay: Duration = .seconds(10)
        /// How often to retry when the car isn't answering (ignition off).
        public var ecuRetryInterval: Duration = .seconds(5)
        /// Consecutive NO DATA replies before a PID is dropped for the session.
        /// Only PIDs that never answered are dropped: once a PID has returned data, a NO DATA
        /// is a missed reply (K-line hiccup), not a sign the car doesn't have it.
        public var noDataDropThreshold = 5
        /// When a PID that has answered before returns NO DATA, the bus gap grows by this
        /// step (a missed reply usually means the request came too soon), up to `maxBusRequestGap`.
        public var busGapStep: Duration = .milliseconds(20)
        public var maxBusRequestGap: Duration = .milliseconds(160)
        /// Consecutive timeouts before assuming the car stopped answering.
        public var timeoutThreshold = 3
        public var timeouts = ELM327.Timeouts()
        public init() {}
    }

    public nonisolated let events: AsyncStream<OBDEvent>
    private let eventContinuation: AsyncStream<OBDEvent>.Continuation

    let elm: ELM327
    private let logger: RawLogger?
    private var config: Configuration
    private var scheduler = PollScheduler()
    private var runTask: Task<Void, Never>?
    var diagnosticsInProgress = 0
    private var noDataCounts: [UInt8: Int] = [:]
    /// PIDs that returned data this session; these are never dropped.
    private var answeredPIDs: Set<UInt8> = []
    /// Misses (NO DATA from answered PIDs) since the bus gap last changed.
    private var missesAtGap = 0
    private var lastMiss: TimeInterval = 0
    /// The gap in use at the last reply, and when that was.
    private var provenGap: Duration = .zero
    private var lastReply: TimeInterval = 0
    /// The current bus gap. It grows after missed replies, and goes back to the last gap that got
    /// an answer when the car turns out to have been switched off.
    public private(set) var busRequestGap: Duration = .zero
    /// Whether the car talks K-line (ISO 9141 / 14230). The bus gap only applies there:
    /// CAN and J1850 ECUs answer back-to-back requests, so a gap would just slow polling.
    public private(set) var isKLine = true
    /// What the UI asked for, before filtering by supported PIDs.
    private var requestedPolls: [PollRequest] = []

    public private(set) var state: ConnectionState = .idle
    public private(set) var adapterInfo: AdapterInfo?
    public private(set) var supportedPIDs: Set<UInt8> = []
    public private(set) var protocolName: String?
    /// The first good `ATRV` reading after connecting, logged to verify the spec's assumption.
    public private(set) var verifiedVoltage: Double?

    public nonisolated var isSimulated: Bool { elm.transport.isSimulated }

    public init(transport: any OBDTransport, logger: RawLogger? = nil, configuration: Configuration = Configuration()) {
        self.logger = logger
        self.config = configuration
        self.elm = ELM327(transport: transport, logger: logger)
        (events, eventContinuation) = AsyncStream<OBDEvent>.makeStream(bufferingPolicy: .bufferingNewest(256))
    }

    // MARK: Control

    public func start() {
        guard runTask == nil else { return }
        runTask = Task { [weak self] in await self?.run() }
    }

    public func stop() async {
        runTask?.cancel()
        let task = runTask
        runTask = nil
        await elm.close()
        await task?.value
        setState(.disconnected(reason: nil))
    }

    public func setPollRequests(_ requests: [PollRequest]) {
        requestedPolls = requests
        applyPollRequests()
    }

    /// Never poll PIDs the car doesn't support (once known), or ones dropped for NO DATA.
    private func applyPollRequests() {
        let filtered = requestedPolls.filter { r in
            guard case .pid(let p) = r.key, !supportedPIDs.isEmpty else { return true }
            return supportedPIDs.contains(p) && (noDataCounts[p] ?? 0) < config.noDataDropThreshold
        }
        scheduler.setRequests(filtered)
    }

    public var budget: PollBudget { scheduler.budget }

    public func wouldExceedBudget(adding request: PollRequest) -> Bool {
        scheduler.wouldExceedBudget(adding: request)
    }

    // MARK: Session loop

    private func run() async {
        var backoff: Duration = .seconds(1)
        await elm.setTimeouts(config.timeouts)
        busRequestGap = config.timeouts.busRequestGap
        provenGap = busRequestGap

        while !Task.isCancelled {
            setState(.searching)
            do {
                try await elm.open()
                setState(.connecting(step: "Resetting adapter"))
                let info = try await elm.initialize(protocol: config.obdProtocol)
                adapterInfo = info
                emit(.adapter(info))
                backoff = .seconds(1)
                try await ecuLoop()
            } catch is CancellationError {
                break
            } catch {
                await logger?.note("session ended: \(error)")
                setState(.disconnected(reason: Self.describe(error)))
            }
            await elm.close()
            guard config.autoReconnect, !Task.isCancelled else { break }
            try? await Task.sleep(for: backoff)
            backoff = min(backoff * 2, config.maxReconnectDelay)
        }
    }

    /// Talks to the car until the link drops. Throws on link loss.
    private func ecuLoop() async throws {
        while !Task.isCancelled {
            setState(.connecting(step: "Waking the car's computer"))
            do {
                let supported = try await discoverPIDs()
                supportedPIDs = supported
                emit(.supportedPIDs(supported))
                await logger?.note("supported PIDs: " + supported.sorted().map { String(format: "%02X", $0) }.joined(separator: " "))
            } catch let error as ELMError where error.meansNoECU || error == .noData || error == .timeout {
                setState(.waitingForECU)
                _ = try? await elm.send("ATPC")
                try await Task.sleep(for: config.ecuRetryInterval)
                continue
            }

            let (dpn, dp) = await elm.describeProtocol()
            protocolName = dpn.map(OBDProtocol.shortName(fromDPN:)) ?? "OBD-II"
            await logger?.note("protocol: \(dpn ?? "?") \(dp ?? "")")
            await applyBusGap(forDPN: dpn)
            await verifyBatteryVoltage()
            noDataCounts = [:]
            answeredPIDs = []
            applyPollRequests()
            setState(.connected(protocolName: protocolName ?? "OBD-II"))

            switch try await pollLoop() {
            case .ecuLost:
                setState(.waitingForECU)
                _ = try? await elm.send("ATPC")
                try await Task.sleep(for: config.ecuRetryInterval)
            }
        }
        throw CancellationError()
    }

    private func discoverPIDs() async throws -> Set<UInt8> {
        var supported = Set<UInt8>()
        var base: UInt8 = 0x00
        while true {
            let frames: [[UInt8]]
            do {
                frames = try await elm.query(service: 0x01, pid: base, expectedResponses: 1,
                                             timeout: base == 0 ? config.timeouts.busInit : nil)
            } catch {
                if base == 0 { throw error }
                break
            }
            let bits = SupportedPIDs.decode(base: base, data: Array(frames[0].dropFirst(2)))
            supported.formUnion(bits)
            let next = base &+ 0x20
            guard next != 0, bits.contains(next) else { break }
            base = next
        }
        return supported.filter { $0 % 0x20 != 0 }
    }

    private func verifyBatteryVoltage() async {
        do {
            let v = try await elm.batteryVoltage()
            verifiedVoltage = v
            emit(.batteryVoltage(v, Date()))
            await logger?.note(String(format: "ATRV verified: %.2f V", v))
        } catch {
            await logger?.note("ATRV failed: \(error)")
        }
    }

    private enum PollExit { case ecuLost }

    private func pollLoop() async throws -> PollExit {
        var lastGood = Self.now()
        var consecutiveTimeouts = 0
        var lastStats = Self.now()

        while !Task.isCancelled {
            if diagnosticsInProgress > 0 {
                try await Task.sleep(for: .milliseconds(50))
                continue
            }
            let now = Self.now()
            guard let key = scheduler.next(now: now) else {
                let delay = scheduler.delayUntilNextDue(now: now) ?? 0.1
                try await Task.sleep(for: .milliseconds(Int(min(max(delay, 0.02), 0.25) * 1000)))
                lastGood = Self.now()  // nothing on the bus requested, so nothing can be stale
                continue
            }

            let started = Self.now()
            var success = false
            do {
                switch key {
                case .pid(let pid):
                    let frames = try await elm.query(service: 0x01, pid: pid, expectedResponses: 1)
                    if let reading = PIDRegistry.decode(frame: frames[0]) {
                        emit(.reading(reading))
                        success = true
                    }
                    noDataCounts[pid] = 0
                    answeredPIDs.insert(pid)
                    consecutiveTimeouts = 0
                    lastGood = Self.now()
                    lastReply = lastGood
                    provenGap = busRequestGap
                case .batteryVoltage:
                    let v = try await elm.batteryVoltage()
                    emit(.batteryVoltage(v, Date()))
                    success = true
                }
            } catch let error as ELMError {
                switch error {
                case .noData:
                    if case .pid(let pid) = key, answeredPIDs.contains(pid) {
                        await noteMissedReply()
                    } else if case .pid(let pid) = key {
                        noDataCounts[pid, default: 0] += 1
                        if noDataCounts[pid]! >= config.noDataDropThreshold {
                            scheduler.remove(key)
                            emit(.pidDropped(pid))
                            await logger?.note(String(format: "PID %02X dropped after repeated NO DATA", pid))
                        }
                    }
                case .timeout:
                    if key.usesBus {
                        consecutiveTimeouts += 1
                        if consecutiveTimeouts >= config.timeoutThreshold { return .ecuLost }
                    }
                case let e where e.meansNoECU:
                    return .ecuLost
                default:
                    break
                }
            }
            // TransportError and CancellationError propagate: the link is gone.

            let finished = Self.now()
            scheduler.record(key, at: finished, latency: finished - started, success: success)

            if scheduler.hasBusItems, let name = protocolName {
                let stale = finished - lastGood > config.staleAfter
                if stale, state.isLive { setState(.stale(protocolName: name)) }
                if !stale, case .stale = state { setState(.connected(protocolName: name)) }
            }
            if finished - lastStats >= 1 {
                lastStats = finished
                emit(.pollStats(rates: scheduler.measuredRates(now: finished), budget: scheduler.budget))
            }
        }
        throw CancellationError()
    }

    /// A PID that answers normally returned NO DATA: most likely the request went out too soon
    /// after the previous reply. Two misses within 10 s widen it one step; a rare one-off
    /// hiccup on a long drive doesn't.
    private func noteMissedReply() async {
        guard isKLine else { return }
        let now = Self.now()
        // Total silence is a car that's been switched off, not a gap that's too short.
        if now - lastReply > Self.silenceMeansOff {
            await restoreProvenGap()
            return
        }
        missesAtGap = now - lastMiss > 10 ? 1 : missesAtGap + 1
        lastMiss = now
        guard missesAtGap >= 2, busRequestGap < config.maxBusRequestGap else { return }
        missesAtGap = 0
        busRequestGap = min(busRequestGap + config.busGapStep, config.maxBusRequestGap)
        await elm.setBusRequestGap(busRequestGap)
        await logger?.note("bus gap widened to \(busRequestGap.components.attoseconds / 1_000_000_000_000_000) ms after missed replies")
    }

    /// No reply at all for this long: the car is off. (An ECU rushed by a short gap still answers
    /// every other request.)
    private static let silenceMeansOff: TimeInterval = 5

    /// Undoes widening that never got an answer, so the next drive isn't polled slowly.
    private func restoreProvenGap() async {
        missesAtGap = 0
        guard isKLine, busRequestGap != provenGap else { return }
        busRequestGap = provenGap
        await elm.setBusRequestGap(busRequestGap)
        await logger?.note("bus gap back to \(busRequestGap.components.attoseconds / 1_000_000_000_000_000) ms: the car stopped answering")
    }

    /// The gap is there for K-line ECUs only. An unknown protocol keeps it (safe default).
    private func applyBusGap(forDPN dpn: String?) async {
        isKLine = dpn.map(OBDProtocol.isKLine(dpn:)) ?? true
        if !isKLine, busRequestGap != .zero {
            busRequestGap = .zero
            await elm.setBusRequestGap(.zero)
            await logger?.note("bus gap off: not a K-line car")
        } else if isKLine, busRequestGap == .zero {
            busRequestGap = config.timeouts.busRequestGap
            provenGap = busRequestGap
            await elm.setBusRequestGap(busRequestGap)
        } else {
            await restoreProvenGap()   // the link dropped before the silence was noticed
        }
    }

    // MARK: Diagnostics

    /// Reads check-engine lamp state, readiness monitors, stored and pending codes,
    /// and the freeze frame. Live polling pauses while this runs.
    public func readDiagnostics() async throws -> DiagnosticsSnapshot {
        try requireCarConnection()
        diagnosticsInProgress += 1
        defer { diagnosticsInProgress -= 1 }

        let monitor: MonitorStatus? = try? await {
            let frames = try await elm.query(service: 0x01, pid: 0x01, expectedResponses: 1)
            return MonitorStatus(data: Array(frames[0].dropFirst(2)))
        }()
        let stored = try await readCodes(service: 0x03)
        let pending = try await readCodes(service: 0x07)
        let freeze = await readFreezeFrame()
        return DiagnosticsSnapshot(monitorStatus: monitor, stored: stored, pending: pending,
                                   freezeFrame: freeze, readAt: Date())
    }

    /// Clears stored codes and freeze frame and resets readiness monitors (service 04).
    /// The only write the app ever makes to the car.
    public func clearCodes(_ confirmation: ClearCodesConfirmation) async throws {
        try requireCarConnection()
        diagnosticsInProgress += 1
        defer { diagnosticsInProgress -= 1 }
        try await elm.clearCodes(confirmation)
    }

    private func readCodes(service: UInt8) async throws -> [DTC] {
        do {
            let frames = try await elm.query(service: service)
            return DTC.parse(frames: frames, service: service)
        } catch ELMError.noData {
            return []   // many ECUs answer NO DATA when there are no codes
        }
    }

    private func readFreezeFrame() async -> FreezeFrame? {
        guard let triggerFrames = try? await elm.query(service: 0x02, pid: 0x02, extra: [0x00], expectedResponses: 1),
              triggerFrames[0].count >= 5 else { return nil }
        let f = triggerFrames[0]
        let trigger = (f[3] == 0 && f[4] == 0) ? nil : DTC(a: f[3], b: f[4])
        guard trigger != nil else { return nil }

        var pids: Set<UInt8> = []
        if let bitmap = try? await elm.query(service: 0x02, pid: 0x00, extra: [0x00], expectedResponses: 1) {
            pids = SupportedPIDs.decode(base: 0, data: Array(bitmap[0].dropFirst(3)))
        }
        var readings: [Reading] = []
        for def in PIDRegistry.all where pids.contains(def.code) {
            if let frames = try? await elm.query(service: 0x02, pid: def.code, extra: [0x00], expectedResponses: 1),
               let reading = PIDRegistry.decode(frame: frames[0]) {
                readings.append(reading)
            }
        }
        return FreezeFrame(triggerCode: trigger, readings: readings)
    }

    func requireCarConnection() throws {
        switch state {
        case .connected, .stale: return
        default: throw ELMError.unableToConnect
        }
    }

    // MARK: Helpers

    private func setState(_ new: ConnectionState) {
        guard new != state else { return }
        state = new
        emit(.state(new))
    }

    private func emit(_ event: OBDEvent) { eventContinuation.yield(event) }

    private static func now() -> TimeInterval { ProcessInfo.processInfo.systemUptime }

    static func describe(_ error: Error) -> String {
        switch error {
        case TransportError.disconnected: return "Adapter disconnected"
        case TransportError.notOpen: return "Adapter not connected"
        case TransportError.unavailable(let why): return why
        case ELMError.timeout: return "Adapter stopped responding"
        case let e as ELMError: return "Adapter error: \(e)"
        default: return error.localizedDescription
        }
    }
}
