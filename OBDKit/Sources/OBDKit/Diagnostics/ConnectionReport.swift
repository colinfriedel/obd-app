import Foundation

/// What the first real connection found: adapter, protocol, battery voltage via `ATRV`,
/// supported PIDs with one raw sample each, the O2 sensor format, VIN, and measured
/// K-line speed. Spec phase 4: "verify PID support, ATRV, and O2 format; fix decoders."
public struct ConnectionReport: Sendable {
    public enum O2Format: Sendable, Equatable {
        /// PIDs 14-1B: volts plus a trim byte. Swings ~0.1-0.9 V in closed loop.
        case narrowband
        /// PIDs 24-2B / 34-3B: equivalence ratio (lambda). Needs the wide-range decoder.
        case wideRange
        /// Both kinds reported; log both and compare before choosing.
        case both
        case notReported

        public var description: String {
            switch self {
            case .narrowband: "Narrowband (PIDs 14-1B): the standard decoder applies."
            case .wideRange: "Wide-range air-fuel sensor upstream (PIDs 24-2B / 34-3B): Drive shows it as lambda."
            case .both: "Both narrowband and wide-range PIDs answered: compare the raw samples below."
            case .notReported: "No O2 sensor PIDs answered."
            }
        }
    }

    public struct Exchange: Sendable, Identifiable {
        public let id = UUID()
        public let command: String
        public let response: String
        public let milliseconds: Int
    }

    public var createdAt = Date()
    public var isSimulated = false
    public var adapter: AdapterInfo?
    public var protocolNumber: String?
    public var protocolDescription: String?
    public var batteryVoltage: Double?
    public var supportedPIDs: Set<UInt8> = []
    /// Supported PIDs this app has no decoder for (worth knowing, not shown as gauges).
    public var undecodedPIDs: [UInt8] = []
    /// One decoded sample per supported PID, with raw bytes.
    public var samples: [Reading] = []
    public var o2Format: O2Format = .notReported
    public var o2SensorsPresent: String?
    public var vin: String?
    /// Measured from back-to-back single-PID requests.
    public var averageLatencyMs: Double?
    public var exchanges: [Exchange] = []

    public var requestsPerSecond: Double? { averageLatencyMs.map { $0 > 0 ? 1000 / $0 : 0 } }

    /// Plain-text version for sharing alongside the raw log.
    public func textSummary() -> String {
        var lines: [String] = []
        lines.append("RSX Gauges connection report, \(createdAt.formatted(date: .abbreviated, time: .standard))")
        if isSimulated { lines.append("SIMULATED (demo mode): not real car data") }
        lines.append("")
        lines.append("Adapter: \(adapter?.stnDevice ?? adapter?.elmVersion ?? "unknown")")
        if let v = adapter?.elmVersion, adapter?.stnDevice != nil { lines.append("ELM version: \(v)") }
        lines.append("Protocol: \(protocolNumber ?? "?") \(protocolDescription ?? "")")
        lines.append("ATRV battery: " + (batteryVoltage.map { String(format: "%.2f V", $0) } ?? "no answer"))
        if let vin { lines.append("VIN: \(vin)") }
        if let rps = requestsPerSecond, let ms = averageLatencyMs {
            lines.append(String(format: "K-line speed: %.0f ms per request, about %.1f requests/sec", ms, rps))
        }
        lines.append("O2: \(o2Format.description)")
        if let present = o2SensorsPresent { lines.append("O2 sensors present: \(present)") }
        lines.append("")
        lines.append("Supported PIDs (\(supportedPIDs.count)): " + supportedPIDs.sorted().map { String(format: "%02X", $0) }.joined(separator: " "))
        if !undecodedPIDs.isEmpty {
            lines.append("No decoder yet: " + undecodedPIDs.map { String(format: "%02X", $0) }.joined(separator: " "))
        }
        lines.append("")
        lines.append("Samples:")
        for s in samples {
            let name = PIDRegistry.definition(for: s.pid)?.name ?? String(format: "PID %02X", s.pid)
            let raw = s.raw.map { String(format: "%02X", $0) }.joined(separator: " ")
            lines.append("  \(String(format: "%02X", s.pid)) \(name): \(Self.describe(s.value))  [\(raw)]")
        }
        lines.append("")
        lines.append("Raw exchanges:")
        for e in exchanges {
            let response = e.response.replacingOccurrences(of: "\r", with: "\\r")
            lines.append("  > \(e.command)  (\(e.milliseconds) ms)")
            lines.append("  < \(response)")
        }
        return lines.joined(separator: "\n")
    }

    static func describe(_ value: PIDValue) -> String {
        switch value {
        case .number(let v): String(format: "%.2f", v)
        case .oxygenSensor(let volts, let trim): String(format: "%.3f V", volts) + (trim.map { String(format: ", trim %+.1f %%", $0) } ?? ", trim unused")
        case .wideRangeOxygen(let lambda, let volts): String(format: "lambda %.3f, %.3f V", lambda, volts)
        case .wideRangeOxygenCurrent(let lambda, let ma): String(format: "lambda %.3f, %.2f mA", lambda, ma)
        case .fuelSystem(let s): s.system1.description
        case .text(let t): t
        }
    }

    /// Picks the O2 format from the supported set.
    static func o2Format(for supported: Set<UInt8>) -> O2Format {
        // What matters for Drive is the upstream sensor (S1). A wide-range upstream with a
        // narrowband downstream (PIDs 34 + 15 on the RSX) is a wide-range car.
        let narrowUp = !supported.isDisjoint(with: [0x14, 0x18])
        let wideUp = !supported.isDisjoint(with: [0x24, 0x28, 0x34, 0x38])
        if wideUp && !narrowUp { return .wideRange }
        let narrow = !supported.isDisjoint(with: Set(UInt8(0x14)...UInt8(0x1B)))
        let wide = !supported.isDisjoint(with: Set(UInt8(0x24)...UInt8(0x2B)).union(Set(UInt8(0x34)...UInt8(0x3B))))
        switch (narrow, wide) {
        case (true, true): return .both
        case (true, false): return .narrowband
        case (false, true): return .wideRange
        default: return .notReported
        }
    }

    /// Parses a Mode 09 PID 02 (VIN) reply. K-line sends several `49 02 nn` frames of 4 data bytes;
    /// CAN sends one long frame with a count byte. Keeps printable characters only.
    static func parseVIN(frames: [[UInt8]]) -> String? {
        var bytes: [UInt8] = []
        for frame in frames where frame.count > 2 && frame[0] == 0x49 && frame[1] == 0x02 {
            bytes += frame.dropFirst(3)
        }
        let text = String(bytes.filter { (0x30...0x5A).contains($0) }.map { Character(UnicodeScalar($0)) })
        return text.count >= 11 ? String(text.suffix(17)) : nil
    }
}

extension ConnectionManager {
    /// Sends one command, timing it. Returns the raw reply (nil on error) and a log entry.
    private func timedExchange(_ command: String, timeout: Duration? = nil) async -> (String?, ConnectionReport.Exchange) {
        let start = ContinuousClock.now
        let raw = try? await elm.send(command, timeout: timeout)
        let ms = Int((ContinuousClock.now - start) / .milliseconds(1))
        return (raw, ConnectionReport.Exchange(command: command, response: ELMParser.stripPrompt(raw ?? "(no reply)"), milliseconds: ms))
    }

    /// Runs the first-connection checks. Live polling pauses while it runs (~5-10 s on K-line).
    public func runConnectionReport() async throws -> ConnectionReport {
        try requireCarConnection()
        diagnosticsInProgress += 1
        defer { diagnosticsInProgress -= 1 }

        var report = ConnectionReport()
        report.isSimulated = isSimulated
        report.adapter = adapterInfo
        report.supportedPIDs = supportedPIDs
        var exchanges: [ConnectionReport.Exchange] = []

        let (rv, e1) = await timedExchange("ATRV")
        exchanges.append(e1)
        report.batteryVoltage = rv.flatMap(ELMParser.voltage(from:))
        let (dpn, e2) = await timedExchange("ATDPN")
        exchanges.append(e2)
        report.protocolNumber = dpn.flatMap { try? ELMParser.lines(from: $0, command: "ATDPN").first }
        let (dp, e3) = await timedExchange("ATDP")
        exchanges.append(e3)
        report.protocolDescription = dp.flatMap { try? ELMParser.lines(from: $0, command: "ATDP").first }

        // One sample of every supported PID, decoded where we can.
        for pid in supportedPIDs.sorted() {
            let command = String(format: "01%02X1", pid)
            let (raw, e) = await timedExchange(command)
            exchanges.append(e)
            guard let raw, let frames = try? ELMParser.obdFrames(from: raw, command: command, mode: 0x01, pid: pid) else { continue }
            if let reading = PIDRegistry.decode(frame: frames[0]) {
                report.samples.append(reading)
                if pid == 0x13 || pid == 0x1D, case .text(let t) = reading.value { report.o2SensorsPresent = t }
            } else {
                report.undecodedPIDs.append(pid)
            }
        }
        report.o2Format = ConnectionReport.o2Format(for: supportedPIDs)

        // VIN (Mode 09). Many 2003 K-line cars don't support it; that's fine.
        let (vin, e4) = await timedExchange("0902", timeout: .seconds(4))
        exchanges.append(e4)
        if let vin, let frames = try? ELMParser.obdFrames(from: vin, command: "0902", mode: 0x09) {
            report.vin = ConnectionReport.parseVIN(frames: frames)
        }

        // K-line speed: 10 back-to-back requests of a supported PID.
        if let pid = [UInt8(0x05), 0x0C, 0x04].first(where: supportedPIDs.contains) {
            let command = String(format: "01%02X1", pid)
            var total = 0.0, count = 0
            for _ in 0..<10 {
                let start = ContinuousClock.now
                if (try? await elm.send(command)) != nil {
                    total += Double((ContinuousClock.now - start) / .microseconds(1)) / 1000
                    count += 1
                }
            }
            if count > 0 { report.averageLatencyMs = total / Double(count) }
        }
        report.exchanges = exchanges
        return report
    }
}
