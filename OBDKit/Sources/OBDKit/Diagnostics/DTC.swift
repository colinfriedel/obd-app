import Foundation

/// A diagnostic trouble code such as P0420.
public struct DTC: Hashable, Sendable, Codable, Comparable, CustomStringConvertible {
    public let code: String

    /// Decodes the two-byte J1979 form: top two bits = letter (P/C/B/U),
    /// next two = first digit, then three hex nibbles.
    public init(a: UInt8, b: UInt8) {
        let letters = ["P", "C", "B", "U"]
        let letter = letters[Int(a >> 6)]
        let d1 = (a >> 4) & 0x03
        let d2 = a & 0x0F
        code = letter + String(format: "%X%X%02X", d1, d2, b)
    }

    /// Validates and normalizes a code string ("p0420" -> "P0420").
    public init?(code raw: String) {
        let s = raw.uppercased()
        guard s.count == 5, let first = s.first, "PCBU".contains(first) else { return nil }
        let digits = s.dropFirst()
        guard let d1 = digits.first, "0123".contains(d1), digits.allSatisfy(\.isHexDigit) else { return nil }
        code = s
    }

    public var bytes: (UInt8, UInt8) {
        let letterBits: UInt8 = ["P": 0, "C": 1, "B": 2, "U": 3][code.first!]!
        let chars = Array(code.dropFirst())
        let d1 = UInt8(String(chars[0]), radix: 16)!
        let d2 = UInt8(String(chars[1]), radix: 16)!
        let b = UInt8(String(chars[2...3]), radix: 16)!
        return (letterBits << 6 | d1 << 4 | d2, b)
    }

    public enum System: String, Sendable, Codable {
        case powertrain, chassis, body, network
    }

    public var system: System {
        switch code.first {
        case "C": return .chassis
        case "B": return .body
        case "U": return .network
        default: return .powertrain
        }
    }

    /// P1xxx, P3xxx, B1/B2, C1/C2, U1/U2 codes are manufacturer specific.
    public var isManufacturerSpecific: Bool {
        let d1 = Array(code)[1]
        if system == .powertrain { return d1 == "1" || d1 == "3" }
        return d1 == "1" || d1 == "2"
    }

    public var description: String { code }
    public static func < (l: DTC, r: DTC) -> Bool { l.code < r.code }

    /// Parses Mode 03/07/0A response frames into codes, skipping 0000 padding.
    ///
    /// K-line (the RSX) sends `43 a1 b1 a2 b2 a3 b3` per line, three codes per line.
    /// CAN adds a count byte after the service byte (odd number of data bytes);
    /// that is detected and skipped too.
    public static func parse(frames: [[UInt8]], service: UInt8) -> [DTC] {
        var codes: [DTC] = []
        for frame in frames {
            guard let first = frame.first, first == service &+ 0x40 else { continue }
            var data = Array(frame.dropFirst())
            if data.count % 2 == 1 { data.removeFirst() }
            var i = 0
            while i + 1 < data.count {
                let a = data[i], b = data[i + 1]
                if a != 0 || b != 0 { codes.append(DTC(a: a, b: b)) }
                i += 2
            }
        }
        var seen = Set<DTC>()
        return codes.filter { seen.insert($0).inserted }
    }
}
