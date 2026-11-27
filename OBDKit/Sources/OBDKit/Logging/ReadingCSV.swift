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

    /// Battery voltage from the adapter (`ATRV`): pid column "ATRV", no raw bytes.
    public static func batteryRow(volts: Double, at date: Date) -> String {
        [RawLogger.timestamp(date), "ATRV", "Battery voltage (adapter)", String(format: "%.3f", volts), "V", ""]
            .map(escape).joined(separator: ",")
    }

    /// Readings and battery samples merged in time order.
    public static func csv(for readings: [Reading], battery: [(date: Date, volts: Double)] = [],
                           prefs: UnitPreferences) -> String {
        var rows: [(Date, String)] = readings.map { ($0.timestamp, row(for: $0, prefs: prefs)) }
        rows += battery.map { ($0.date, batteryRow(volts: $0.volts, at: $0.date)) }
        rows.sort { $0.0 < $1.0 }
        return ([header] + rows.map(\.1)).joined(separator: "\n") + "\n"
    }

    static func escape(_ field: String) -> String {
        guard field.contains(where: { $0 == "," || $0 == "\"" || $0 == "\n" }) else { return field }
        return "\"" + field.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }
}
