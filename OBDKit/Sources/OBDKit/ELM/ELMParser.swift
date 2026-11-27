import Foundation

public enum ELMError: Error, Equatable, Sendable {
    /// The car's computer did not answer this request (common for unsupported PIDs).
    case noData
    /// The adapter could not talk to the car (ignition off, wrong protocol).
    case unableToConnect
    /// K-line bus initialization failed (ignition off, or the bus is busy).
    case busInitError
    case busError
    case canError
    case dataError
    /// The adapter did not understand the command (`?`).
    case unknownCommand
    case stopped
    case bufferFull
    /// The adapter reset itself (often low voltage while cranking).
    case adapterReset
    /// No `>` prompt arrived in time.
    case timeout
    /// The car returned a negative response (`7F mode code`).
    case negativeResponse(mode: UInt8, code: UInt8)
    /// The response could not be understood.
    case malformed(String)
    /// Refused by the read-only command policy.
    case commandNotAllowed(String)
    case transport(String)

    /// Errors that mean "the car is not talking", as opposed to "this PID isn't there".
    public var meansNoECU: Bool {
        switch self {
        case .unableToConnect, .busInitError, .busError, .canError: return true
        default: return false
        }
    }
}

/// Pure functions that turn raw ELM327 text into lines and bytes.
public enum ELMParser {
    /// Status lines the ELM prints that carry no data.
    private static let noiseLines: [String] = ["SEARCHING...", "OK"]

    private static let errorLines: [(String, ELMError)] = [
        ("NO DATA", .noData),
        ("UNABLE TO CONNECT", .unableToConnect),
        ("BUS INIT: ...ERROR", .busInitError),
        ("BUS INIT:...ERROR", .busInitError),
        ("BUS ERROR", .busError),
        ("CAN ERROR", .canError),
        ("DATA ERROR", .dataError),
        ("<DATA ERROR", .dataError),
        ("FB ERROR", .busError),
        ("<RX ERROR", .dataError),
        ("STOPPED", .stopped),
        ("BUFFER FULL", .bufferFull),
        ("LV RESET", .adapterReset),
        ("ACT ALERT", .adapterReset),
        ("?", .unknownCommand),
    ]

    /// Removes the trailing `>` prompt and NUL bytes.
    public static func stripPrompt(_ raw: String) -> String {
        var s = raw.replacingOccurrences(of: "\0", with: "")
        if let i = s.lastIndex(of: ">") { s.removeSubrange(i...) }
        return s
    }

    /// Splits a raw reply into meaningful lines: drops the echo, blank lines,
    /// `SEARCHING...` and `BUS INIT: ...OK`. Throws on ELM error lines.
    /// `OK` is kept only when it is the whole reply (for AT commands).
    public static func lines(from raw: String, command: String) throws -> [String] {
        let echo = command.uppercased().filter { !$0.isWhitespace }
        var result: [String] = []
        let parts = stripPrompt(raw)
            .split(whereSeparator: { $0 == "\r" || $0 == "\n" })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }

        for line in parts {
            let upper = line.uppercased()
            if !echo.isEmpty, upper.filter({ !$0.isWhitespace }) == echo { continue }

            // "BUS INIT: ...OK" can be followed by data on the same line on some firmware.
            if upper.hasPrefix("BUS INIT") {
                if upper.contains("ERROR") { throw ELMError.busInitError }
                if let range = upper.range(of: "OK") {
                    let rest = line[range.upperBound...].trimmingCharacters(in: .whitespaces)
                    if !rest.isEmpty { result.append(rest) }
                }
                continue
            }
            if upper.hasPrefix("SEARCHING") {
                let rest = String(line.dropFirst("SEARCHING...".count)).trimmingCharacters(in: .whitespaces)
                if !rest.isEmpty { result.append(rest) }
                continue
            }
            if let (_, error) = errorLines.first(where: { upper == $0.0 || (upper.hasPrefix($0.0) && $0.0.count > 1) }) {
                throw error
            }
            result.append(line)
        }
        if result.count > 1 { result.removeAll { noiseLines.contains($0.uppercased()) } }
        return result
    }

    /// Parses one line of hex ("41 05 7B" or "41057B") into bytes.
    public static func bytes(fromHexLine line: String) throws -> [UInt8] {
        var hex = line.filter { !$0.isWhitespace }
        // CAN multi-frame lines look like "0: 43 01..."; strip a frame index if present.
        if let colon = hex.firstIndex(of: ":") { hex = String(hex[hex.index(after: colon)...]) }
        guard !hex.isEmpty, hex.count % 2 == 0 else { throw ELMError.malformed(line) }
        var out: [UInt8] = []
        out.reserveCapacity(hex.count / 2)
        var idx = hex.startIndex
        while idx < hex.endIndex {
            let next = hex.index(idx, offsetBy: 2)
            guard let b = UInt8(hex[idx..<next], radix: 16) else { throw ELMError.malformed(line) }
            out.append(b)
            idx = next
        }
        return out
    }

    /// Parses an OBD reply into frames, keeping only frames that answer `mode`
    /// (and `pid`, when given). Throws on negative responses.
    public static func obdFrames(from raw: String, command: String, mode: UInt8, pid: UInt8? = nil) throws -> [[UInt8]] {
        let frames = try lines(from: raw, command: command).map(bytes(fromHexLine:))
        var matching: [[UInt8]] = []
        for frame in frames {
            guard let first = frame.first else { continue }
            if first == 0x7F, frame.count >= 3, frame[1] == mode {
                // 0x78 = "response pending"; the real answer follows on another line.
                if frame[2] == 0x78 { continue }
                throw ELMError.negativeResponse(mode: frame[1], code: frame[2])
            }
            guard first == mode &+ 0x40 else { continue }
            if let pid {
                guard frame.count >= 2, frame[1] == pid else { continue }
            }
            matching.append(frame)
        }
        if matching.isEmpty {
            if frames.isEmpty { throw ELMError.noData }
            throw ELMError.malformed(raw)
        }
        return matching
    }

    /// Parses `ATRV` output such as "12.6V" or "12.6".
    public static func voltage(from raw: String) -> Double? {
        guard let line = try? lines(from: raw, command: "ATRV").first else { return nil }
        let digits = line.uppercased().replacingOccurrences(of: "V", with: "").trimmingCharacters(in: .whitespaces)
        return Double(digits)
    }
}
