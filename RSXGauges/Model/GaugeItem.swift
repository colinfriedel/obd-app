import DipstickDesign
import Foundation
import OBDKit

/// Something a gauge or tile can show: a Mode 01 PID, or battery voltage from the adapter.
nonisolated enum GaugeItem: Hashable, Codable, Identifiable, Sendable {
    case pid(UInt8)
    case battery

    static let coolant = GaugeItem.pid(0x05)
    static let shortTermTrim = GaugeItem.pid(0x06)
    static let longTermTrim = GaugeItem.pid(0x07)
    static let manifoldPressure = GaugeItem.pid(0x0B)
    static let rpm = GaugeItem.pid(0x0C)
    static let speed = GaugeItem.pid(0x0D)
    static let timing = GaugeItem.pid(0x0E)
    static let intakeAir = GaugeItem.pid(0x0F)
    static let maf = GaugeItem.pid(0x10)
    static let throttle = GaugeItem.pid(0x11)
    static let load = GaugeItem.pid(0x04)
    static let fuelSystem = GaugeItem.pid(0x03)
    static let o2Upstream = GaugeItem.pid(0x14)
    static let o2Downstream = GaugeItem.pid(0x15)
    static let airFuelUpstream = GaugeItem.pid(0x34)

    var id: String {
        switch self {
        case .pid(let p): String(format: "pid-%02X", p)
        case .battery: "battery"
        }
    }

    var definition: PIDDefinition? {
        if case .pid(let p) = self { return PIDRegistry.definition(for: p) }
        return nil
    }

    var nativeUnit: OBDUnit { definition?.unit ?? .volts }

    /// Small-caps tile label.
    var label: String { definition?.shortName ?? "BATTERY" }

    /// Sentence-case name short enough for the CarPlay tile ("Coolant", "LT trim").
    var tileName: String {
        switch self {
        case .battery: "Battery"
        case .coolant: "Coolant"
        case .intakeAir: "Intake air"
        case .longTermTrim: "LT trim"
        case .shortTermTrim: "ST trim"
        case .manifoldPressure: "MAP"
        case .rpm: "RPM"
        case .speed: "Speed"
        case .timing: "Timing"
        case .maf: "MAF"
        case .throttle: "Throttle"
        case .load: "Load"
        case .fuelSystem: "Fuel loop"
        case .o2Upstream: "O2 up"
        case .o2Downstream: "O2 down"
        case .airFuelUpstream: "Air-fuel"
        default: label.count <= 4 ? label : label.capitalized
        }
    }

    /// Full name, used by VoiceOver and the add-item list.
    var name: String { definition?.name ?? "Battery voltage" }

    var explanation: String {
        definition?.explanation
            ?? "Battery voltage measured by the adapter at the diagnostic connector. About 12.4-12.7 V with the engine off, roughly 13.9-15.1 V when the alternator is charging (service manual test at 2,000 rpm)."
    }

    /// Text-only items (fuel system status, O2 sensors present) can't be drawn as gauges.
    var isNumeric: Bool { definition.map { $0.unit != .none } ?? true }

    var nominalRate: Double {
        switch self {
        case .battery: 0.5
        case .pid: definition?.pollClass.nominalRate ?? 0.2
        }
    }

    var pollRequest: PollRequest {
        switch self {
        case .battery: .battery(every: 2)
        case .pid(let p): PollRequest(key: .pid(p), rate: nominalRate)
        }
    }

    var nativeRange: ClosedRange<Double> {
        switch self {
        case .battery: 8...16
        case .pid: definition?.gaugeRange ?? 0...100
        }
    }

    // MARK: Display

    func display(_ native: Double, _ prefs: UnitPreferences) -> DisplayValue {
        UnitConverter.display(native, unit: nativeUnit, prefs: prefs)
    }

    func unitSymbol(_ prefs: UnitPreferences) -> String { display(0, prefs).symbol }

    func displayRange(_ prefs: UnitPreferences) -> ClosedRange<Double> {
        let a = display(nativeRange.lowerBound, prefs).value
        let b = display(nativeRange.upperBound, prefs).value
        return min(a, b)...max(a, b)
    }

    /// Formats a value that is already in display units.
    func format(_ value: Double, _ prefs: UnitPreferences) -> String {
        let decimals: Int
        var signed = false
        switch self {
        case .battery: decimals = 1
        case .pid(let p):
            switch p {
            case 0x06, 0x07: decimals = 1; signed = true
            case 0x14, 0x15: decimals = 2
            case 0x24, 0x34: decimals = 2
            case 0x10, 0x42: decimals = 1
            case 0x0B, 0x33: decimals = prefs.pressure == .psi ? 1 : 0
            default: decimals = 0
            }
        }
        let text = String(format: "%.\(decimals)f", value)
        if signed && value > 0 { return "+" + text }
        if text.hasPrefix("-") && Double(text) == 0 { return String(text.dropFirst()) }
        return text
    }

    /// Native value -> formatted display text.
    func text(native: Double, _ prefs: UnitPreferences) -> String { format(display(native, prefs).value, prefs) }

    func spokenUnit(_ symbol: String) -> String {
        switch symbol {
        case "°F": "degrees Fahrenheit"
        case "°C": "degrees Celsius"
        case "V": "volts"
        case "%": "percent"
        case "mph": "miles per hour"
        case "km/h": "kilometers per hour"
        case "kPa": "kilopascals"
        case "psi": "p s i"
        case "rpm": "r p m"
        case "g/s": "grams per second"
        case "°": "degrees"
        case "s": "seconds"
        case "mi": "miles"
        case "km": "kilometers"
        default: symbol
        }
    }

    /// "Coolant temperature, 195 degrees Fahrenheit" / "Coolant temperature, no data".
    func accessibilityText(valueText: String?, prefs: UnitPreferences) -> String {
        guard let valueText else { return "\(name), no data" }
        return "\(name), \(valueText) \(spokenUnit(unitSymbol(prefs)))"
    }

    /// Items the user can add to a Live layout, given what the car supports.
    static func available(supported: Set<UInt8>) -> [GaugeItem] {
        let pids = PIDRegistry.supported(by: supported)
            .filter { $0.code != 0x13 && $0.code != 0x1C }   // static info, not live data
            .map { GaugeItem.pid($0.code) }
        return [.battery] + pids
    }
}
