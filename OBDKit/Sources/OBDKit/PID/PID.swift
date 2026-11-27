import Foundation

/// A decoded Mode 01/02 value.
public enum PIDValue: Sendable, Equatable {
    case number(Double)
    /// Narrowband O2: sensor volts and the short-term trim byte (nil when the ECU reports 0xFF, unused).
    case oxygenSensor(volts: Double, trim: Double?)
    /// Wide-range O2 (PIDs 24-2B): equivalence ratio (lambda) and sensor volts.
    case wideRangeOxygen(lambda: Double, volts: Double)
    /// Wide-range O2, current type (PIDs 34-3B): equivalence ratio (lambda) and sensor current.
    case wideRangeOxygenCurrent(lambda: Double, milliamps: Double)
    case fuelSystem(FuelSystemStatus)
    case text(String)

    /// The number a gauge shows, if this value has one.
    public var primary: Double? {
        switch self {
        case .number(let v): return v
        case .oxygenSensor(let volts, _): return volts
        case .wideRangeOxygen(let lambda, _), .wideRangeOxygenCurrent(let lambda, _): return lambda
        case .fuelSystem, .text: return nil
        }
    }
}

/// PID 03, fuel system status (bank 1 shown; the RSX has one bank).
public struct FuelSystemStatus: Sendable, Equatable {
    public enum Loop: Sendable, Equatable {
        case notReported
        case openLoopColdEngine
        case closedLoop
        case openLoopLoadOrDecel
        case openLoopFault
        case closedLoopFault
        case unknown(UInt8)

        public var description: String {
            switch self {
            case .notReported: return "Not reported"
            case .openLoopColdEngine: return "Open loop (engine not warm yet)"
            case .closedLoop: return "Closed loop (using O2 sensor)"
            case .openLoopLoadOrDecel: return "Open loop (heavy load or decel fuel cut)"
            case .openLoopFault: return "Open loop (system fault)"
            case .closedLoopFault: return "Closed loop (one O2 sensor faulty)"
            case .unknown(let b): return String(format: "Unknown (0x%02X)", b)
            }
        }

        public var shortDescription: String {
            switch self {
            case .closedLoop: return "CLOSED"
            case .closedLoopFault: return "CLOSED*"
            case .notReported: return "--"
            case .unknown: return "?"
            default: return "OPEN"
            }
        }

        init(byte: UInt8) {
            switch byte {
            case 0x00: self = .notReported
            case 0x01: self = .openLoopColdEngine
            case 0x02: self = .closedLoop
            case 0x04: self = .openLoopLoadOrDecel
            case 0x08: self = .openLoopFault
            case 0x10: self = .closedLoopFault
            default: self = .unknown(byte)
            }
        }
    }

    public var system1: Loop
    public var system2: Loop

    public init(a: UInt8, b: UInt8) {
        system1 = Loop(byte: a)
        system2 = Loop(byte: b)
    }
}

/// How often an item wants fresh data. The scheduler turns these into nominal rates
/// and shares whatever K-line bandwidth exists in proportion.
public enum PollClass: String, Sendable, Codable, CaseIterable {
    /// Fuel trims, O2, throttle: every cycle (~1.5 req/s nominal each).
    case fast
    /// Load, RPM, speed: ~0.5 req/s.
    case medium
    /// Coolant, intake air temp: every few seconds (~0.2 req/s).
    case slow

    public var nominalRate: Double {
        switch self {
        case .fast: return 1.5
        case .medium: return 0.5
        case .slow: return 0.2
        }
    }
}

/// Spec section 4 tiers: what earns screen space while driving.
public enum PIDTier: Int, Sendable, Codable, Comparable {
    case driveAlways = 1, glance = 2, diagnostic = 3
    public static func < (l: PIDTier, r: PIDTier) -> Bool { l.rawValue < r.rawValue }
}

/// A Mode 01 PID the app knows how to decode.
public struct PIDDefinition: Sendable, Identifiable, Hashable {
    public var id: UInt8 { code }
    public let code: UInt8
    public let name: String
    /// Small-caps label for tiles ("COOLANT").
    public let shortName: String
    public let unit: OBDUnit
    public let dataBytes: Int
    /// Suggested gauge range in the native unit.
    public let gaugeRange: ClosedRange<Double>
    public let tier: PIDTier
    public let pollClass: PollClass
    /// Glossary copy for the Reference screen and tile detail sheets.
    public let explanation: String
    let decoder: @Sendable ([UInt8]) -> PIDValue?

    public init(code: UInt8, name: String, shortName: String, unit: OBDUnit, dataBytes: Int,
                gaugeRange: ClosedRange<Double>, tier: PIDTier, pollClass: PollClass,
                explanation: String, decoder: @escaping @Sendable ([UInt8]) -> PIDValue?) {
        self.code = code
        self.name = name
        self.shortName = shortName
        self.unit = unit
        self.dataBytes = dataBytes
        self.gaugeRange = gaugeRange
        self.tier = tier
        self.pollClass = pollClass
        self.explanation = explanation
        self.decoder = decoder
    }

    /// Decodes the data bytes that follow `41 <pid>` (or `42 <pid> <frame>`).
    /// Returns nil when there are too few bytes.
    public func decode(_ data: [UInt8]) -> PIDValue? {
        guard data.count >= dataBytes else { return nil }
        return decoder(Array(data.prefix(dataBytes)))
    }

    public var hexCode: String { String(format: "%02X", code) }

    public static func == (l: PIDDefinition, r: PIDDefinition) -> Bool { l.code == r.code }
    public func hash(into h: inout Hasher) { h.combine(code) }
}

/// One decoded reading with its raw bytes (kept for logs and decoder verification).
public struct Reading: Sendable, Equatable {
    public let pid: UInt8
    public let value: PIDValue
    public let raw: [UInt8]
    public let timestamp: Date

    public init(pid: UInt8, value: PIDValue, raw: [UInt8], timestamp: Date = Date()) {
        self.pid = pid
        self.value = value
        self.raw = raw
        self.timestamp = timestamp
    }
}
