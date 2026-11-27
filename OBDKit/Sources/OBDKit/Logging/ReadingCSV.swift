import Foundation

/// CSV export of decoded readings (Settings > Log export).
///
/// Columns: `timestamp,pid,name,value,unit,raw`. Values are in the user's display units;
/// raw holds the original hex bytes so decoders can be re-checked later.
public enum ReadingCSV {
    public static let header = "timestamp,pid,name,value,unit,raw"

    public static func row(for reading: Reading, prefs: UnitPreferences) -> String {
        let def = PIDRegistry.definition(for: reading.pid)
        let name = def?.name ?? String(format: "PID %02X", reading.pid)
        var value = ""
        var unit = ""
        switch reading.value {
        case .fuelSystem(let status):
            value = status.system1.shortDescription
        case .text(let text):
            value = text
        case .oxygenSensor, .number, .wideRangeOxygen, .wideRangeOxygenCurrent:
            if let v = reading.value.primary {
                let d = UnitConverter.display(v, unit: def?.unit ?? .none, prefs: prefs)
                value = String(format: "%.3f", d.value)
                unit = d.symbol
            }
        }
        let raw = reading.raw.map { String(format: "%02X", $0) }.joined(separator: " ")
        return [RawLogger.timestamp(reading.timestamp), String(format: "%02X", reading.pid), name, value, unit, raw]
            .map(escape).joined(separator: ",")
    }

    public static func csv(for readings: [Reading], prefs: UnitPreferences) -> String {
        ([header] + readings.map { row(for: $0, prefs: prefs) }).joined(separator: "\n") + "\n"
    }

    static func escape(_ field: String) -> String {
        guard field.contains(where: { $0 == "," || $0 == "\"" || $0 == "\n" }) else { return field }
        return "\"" + field.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }
}
