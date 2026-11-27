import Foundation

/// A demo-mode responder that behaves like an ELM327 on a K-line car:
/// a warm-up from cold, a repeating 60 s drive loop, closed-loop O2 switching,
/// one stored and one pending code, and a working "clear codes".
///
/// This is SIMULATED data for Demo mode and tests. It must never be used on a real connection.
public struct SimulatedRSX: MockResponder {
    public var storedCodes: [String] = ["P0420"]
    public var pendingCodes: [String] = ["P0141"]
    /// Seconds to fast-forward, so the demo can start warm.
    public var timeOffset: TimeInterval
    private var monitorsReset = false
    private var busInitialized = false

    /// Mode 01 PIDs the simulated ECU answers.
    public static let supportedMode01: Set<UInt8> = [
        0x01, 0x03, 0x04, 0x05, 0x06, 0x07, 0x0B, 0x0C, 0x0D,
        0x0E, 0x0F, 0x10, 0x11, 0x13, 0x14, 0x15, 0x1C,
    ]
    /// Mode 02 (freeze frame) PIDs the simulated ECU answers.
    public static let supportedMode02: Set<UInt8> = [
        0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x0B, 0x0C, 0x0D, 0x0E, 0x0F, 0x11,
    ]

    public init(startWarm: Bool = false) {
        timeOffset = startWarm ? 400 : 0
    }

    public mutating func reply(to command: MockCommand, elapsed: TimeInterval) -> String {
        let t = elapsed + timeOffset
        let cmd = command.normalized
        switch cmd {
        case "ATZ", "ATWS": busInitialized = false; return "\rELM327 v1.4b"
        case "ATI": return "ELM327 v1.4b"
        case "STI", "STDI": return "Demo adapter (simulated)"
        case "ATRV": return String(format: "%.1fV", 14.1 + 0.1 * sin(t / 7))
        case "ATDPN": return "A5"
        case "ATDP": return "AUTO, ISO 14230-4 (KWP FAST)"
        case "ATPC": busInitialized = false; return "OK"
        default: break
        }
        if command.isAT || cmd.hasPrefix("ST") { return "OK" }

        let bytes = Self.hexBytes(cmd)
        guard let mode = bytes.first else { return "?" }

        var prefix = ""
        if !busInitialized {
            busInitialized = true
            prefix = "SEARCHING...\rBUS INIT: ...OK\r"
        }

        switch mode {
        case 0x01:
            guard bytes.count == 2 else { return "?" }
            return prefix + mode01(pid: bytes[1], t: t)
        case 0x02:
            guard bytes.count >= 2 else { return "?" }
            return prefix + mode02(pid: bytes[1])
        case 0x03:
            return prefix + Self.dtcFrames(mode: 0x43, codes: storedCodes)
        case 0x07:
            return prefix + Self.dtcFrames(mode: 0x47, codes: pendingCodes)
        case 0x04:
            storedCodes = []
            pendingCodes = []
            monitorsReset = true
            return prefix + "44"
        default:
            return prefix + "NO DATA"
        }
    }

    // MARK: Mode 01 / 02

    private func mode01(pid: UInt8, t: TimeInterval) -> String {
        if pid == 0x00 { return Self.format([0x41, 0x00] + Self.bitmap(Self.supportedMode01, base: 0x00)) }
        if pid == 0x01 { return Self.format([0x41, 0x01] + monitorBytes()) }
        guard Self.supportedMode01.contains(pid),
              let data = Self.encode(pid: pid, state: EngineState(t: t)) else { return "NO DATA" }
        return Self.format([0x41, pid] + data)
    }

    private func mode02(pid: UInt8) -> String {
        if pid == 0x00 { return Self.format([0x42, 0x00, 0x00] + Self.bitmap(Self.supportedMode02, base: 0x00)) }
        if pid == 0x02 {
            let dtc = storedCodes.first.flatMap(DTC.init(code:))?.bytes ?? (0, 0)
            return Self.format([0x42, 0x02, 0x00, dtc.0, dtc.1])
        }
        guard !storedCodes.isEmpty, Self.supportedMode02.contains(pid),
              let data = Self.encode(pid: pid, state: EngineState(t: 140)) else { return "NO DATA" }
        return Self.format([0x42, pid, 0x00] + data)
    }

    private func monitorBytes() -> [UInt8] {
        let mil: UInt8 = storedCodes.isEmpty ? 0 : 0x80
        let a = mil | UInt8(min(storedCodes.count, 0x7F))
        let b: UInt8 = 0x07                 // misfire, fuel, components: available, complete; spark ignition
        let c: UInt8 = 0x65                 // catalyst, EVAP, O2 sensor, O2 heater available
        let d: UInt8 = monitorsReset ? 0x65 : 0x04   // EVAP incomplete (or everything after a clear)
        return [a, b, c, d]
    }

    // MARK: Engine model

    struct EngineState {
        var coolant: Double, iat: Double, rpm: Double, speed: Double
        var throttle: Double, load: Double, map: Double, maf: Double
        var timing: Double, stft: Double, ltft: Double
        var o2Up: Double, o2Down: Double, fuelStatus: UInt8

        init(t: TimeInterval) {
            let warm = 1 - exp(-t / 60)
            coolant = t < 240 ? 25 + 65 * warm : 89 + 2.5 * sin(2 * .pi * t / 90)
            iat = 28 + 6 * (1 - exp(-t / 200)) + 0.5 * sin(t / 11)

            // Repeating 60 s drive loop: idle, accelerate, cruise, decelerate, idle.
            let p = t.truncatingRemainder(dividingBy: 60)
            let wobble = sin(t * 3.7) * 0.5 + sin(t * 1.3) * 0.5
            var decel = false
            switch p {
            case ..<10:
                rpm = 750 + 15 * wobble; speed = 0; throttle = 12; load = 22; timing = 12
            case ..<20:
                let k = (p - 10) / 10
                let gear = (p - 10).truncatingRemainder(dividingBy: 3.4) / 3.4
                rpm = 2000 + 2500 * gear; speed = 90 * k; throttle = 45; load = 70; timing = 25
            case ..<45:
                rpm = 2600 + 40 * wobble; speed = 90 + 2 * wobble; throttle = 20; load = 35; timing = 35
            case ..<55:
                let k = (p - 45) / 10
                rpm = 1500 - 700 * k; speed = 90 * (1 - k); throttle = 12; load = 10; timing = 40; decel = true
            default:
                rpm = 750 + 15 * wobble; speed = 0; throttle = 12; load = 22; timing = 12
            }
            map = 20 + load * 0.9
            maf = rpm / 1000 * load * 0.12

            let closedLoop = coolant > 60 && t > 30
            fuelStatus = decel ? 0x04 : (closedLoop ? 0x02 : 0x01)
            ltft = 2.3
            if fuelStatus == 0x02 {
                stft = 3 * sin(2 * .pi * t / 1.3) + 0.8 * sin(t * 5.1)
                o2Up = sin(2 * .pi * t / 1.2) > 0 ? 0.82 + 0.04 * sin(t * 7) : 0.12 + 0.03 * sin(t * 9)
            } else {
                stft = 0
                o2Up = decel ? 0.05 : 0.45
            }
            o2Down = 0.65 + 0.03 * sin(t / 3)
        }
    }

    /// Encodes data bytes for a Mode 01/02 PID (the inverse of the J1979 formulas).
    static func encode(pid: UInt8, state s: EngineState) -> [UInt8]? {
        func byte(_ v: Double) -> UInt8 { UInt8(max(0, min(255, v.rounded()))) }
        func word(_ v: Double) -> [UInt8] {
            let w = UInt16(max(0, min(65535, v.rounded())))
            return [UInt8(w >> 8), UInt8(w & 0xFF)]
        }
        let trimByte: (Double) -> UInt8 = { byte($0 * 128 / 100 + 128) }
        switch pid {
        case 0x03: return [s.fuelStatus, 0x00]
        case 0x04: return [byte(s.load * 255 / 100)]
        case 0x05: return [byte(s.coolant + 40)]
        case 0x06: return [trimByte(s.stft)]
        case 0x07: return [trimByte(s.ltft)]
        case 0x0B: return [byte(s.map)]
        case 0x0C: return word(s.rpm * 4)
        case 0x0D: return [byte(s.speed)]
        case 0x0E: return [byte((s.timing + 64) * 2)]
        case 0x0F: return [byte(s.iat + 40)]
        case 0x10: return word(s.maf * 100)
        case 0x11: return [byte(s.throttle * 255 / 100)]
        case 0x13: return [0x03]                      // bank 1 sensors 1 and 2 present
        case 0x14: return [byte(s.o2Up * 200), trimByte(s.stft)]
        case 0x15: return [byte(s.o2Down * 200), 0xFF]
        case 0x1C: return [0x01]                      // OBD-II as defined by CARB
        default: return nil
        }
    }

    // MARK: Helpers

    static func bitmap(_ pids: Set<UInt8>, base: UInt8) -> [UInt8] {
        var bits: UInt32 = 0
        for pid in pids where pid > base && pid <= base &+ 0x20 {
            bits |= 1 << (31 - UInt32(pid - base - 1))
        }
        return [UInt8(bits >> 24), UInt8((bits >> 16) & 0xFF), UInt8((bits >> 8) & 0xFF), UInt8(bits & 0xFF)]
    }

    /// K-line style DTC response: one line per 3 codes, each `4x` + 6 bytes, padded with zeros.
    static func dtcFrames(mode: UInt8, codes: [String]) -> String {
        let pairs = codes.compactMap { DTC(code: $0)?.bytes }
        if pairs.isEmpty { return format([mode, 0, 0, 0, 0, 0, 0]) }
        var lines: [String] = []
        var i = 0
        while i < pairs.count {
            var frame: [UInt8] = [mode]
            for j in 0..<3 {
                if i + j < pairs.count { frame += [pairs[i + j].0, pairs[i + j].1] } else { frame += [0, 0] }
            }
            lines.append(format(frame))
            i += 3
        }
        return lines.joined(separator: "\r")
    }

    static func format(_ bytes: [UInt8]) -> String {
        bytes.map { String(format: "%02X", $0) }.joined(separator: " ")
    }

    static func hexBytes(_ s: String) -> [UInt8] {
        var out: [UInt8] = []
        var idx = s.startIndex
        while let next = s.index(idx, offsetBy: 2, limitedBy: s.endIndex), idx < s.endIndex {
            guard let b = UInt8(s[idx..<next], radix: 16) else { return [] }
            out.append(b)
            idx = next
        }
        return out
    }
}

extension MockTransport {
    /// Demo mode: a simulated RSX with realistic K-line latency.
    public static func demo(startWarm: Bool = true) -> MockTransport {
        var options = Options()
        options.latency = .milliseconds(120)
        return MockTransport(displayName: "Demo (simulated RSX)", responder: SimulatedRSX(startWarm: startWarm), options: options)
    }
}
