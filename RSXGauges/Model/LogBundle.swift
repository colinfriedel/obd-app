import Foundation
import OBDKit

/// "Share all logs": every raw adapter log, a CSV decoded from each, and a README, zipped
/// into one file to send somewhere (a Claude chat, email, AirDrop).
nonisolated enum LogBundle {
    enum Failure: LocalizedError {
        case noLogs
        case zip(String)
        var errorDescription: String? {
            switch self {
            case .noLogs: "No logs yet."
            case .zip(let reason): "Couldn't make the zip: \(reason)"
            }
        }
    }

    /// Builds the zip in the temporary directory and returns its URL.
    /// - Parameters:
    ///   - guests: log file names recorded on a guest car.
    ///   - current: the session still being written, if any.
    static func make(from logDirectory: URL, guests: Set<String>, current: String?,
                     units: UnitPreferences, now: Date = Date()) throws -> URL {
        let fm = FileManager.default
        let logs = ((try? fm.contentsOfDirectory(at: logDirectory, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "log" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        guard !logs.isEmpty else { throw Failure.noLogs }

        let day = DateFormatter()
        day.locale = Locale(identifier: "en_US_POSIX")
        day.dateFormat = "yyyy-MM-dd"
        let name = "rsx-gauges-logs-\(day.string(from: now))"

        let work = fm.temporaryDirectory.appendingPathComponent("log-bundle-\(UUID().uuidString)", isDirectory: true)
        let staging = work.appendingPathComponent(name, isDirectory: true)
        let rawDir = staging.appendingPathComponent("raw", isDirectory: true)
        let csvDir = staging.appendingPathComponent("csv", isDirectory: true)
        try fm.createDirectory(at: rawDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: csvDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: work) }

        var index: [String] = []
        for log in logs {
            let base = log.deletingPathExtension().lastPathComponent
            try fm.copyItem(at: log, to: rawDir.appendingPathComponent(log.lastPathComponent))
            let text = (try? String(contentsOf: log, encoding: .utf8)) ?? ""
            let samples = ReadingCSV.samples(fromRawLog: text)
            var tags: [String] = []
            // Demo sessions open with "# link open: Demo (simulated RSX)".
            if text.prefix(300).contains("link open: Demo") { tags.append("DEMO, simulated data, not the car") }
            if guests.contains(log.lastPathComponent) { tags.append("guest car") }
            if log.lastPathComponent == current { tags.append("current session, still recording") }
            let count = samples.readings.count + samples.battery.count
            if count > 0 {
                let csv = ReadingCSV.csv(for: samples.readings, battery: samples.battery, prefs: units)
                try csv.write(to: csvDir.appendingPathComponent(base + ".csv"), atomically: true, encoding: .utf8)
            }
            let what = count == 0 ? "no readings (adapter only, or the car never answered)"
                : count == 1 ? "1 reading" : "\(count) readings"
            index.append("- \(base): \(what)" + (tags.isEmpty ? "" : " (\(tags.joined(separator: "; ")))"))
        }

        try readme(index: index, units: units, now: now)
            .write(to: staging.appendingPathComponent("README.txt"), atomically: true, encoding: .utf8)

        let dest = fm.temporaryDirectory.appendingPathComponent(name + ".zip")
        try? fm.removeItem(at: dest)
        // Asking to read a folder "for uploading" makes iOS hand back a zip of it.
        var coordError: NSError?
        var copyError: Error?
        NSFileCoordinator().coordinate(readingItemAt: staging, options: .forUploading, error: &coordError) { zip in
            do { try fm.copyItem(at: zip, to: dest) } catch { copyError = error }
        }
        if let error = coordError ?? copyError { throw Failure.zip(error.localizedDescription) }
        return dest
    }

    private static func readme(index: [String], units: UnitPreferences, now: Date) -> String {
        let temp = units.temperature == .fahrenheit ? "°F" : "°C"
        let speed = units.speed == .milesPerHour ? "mph" : "km/h"
        let pressure = units.pressure == .psi ? "psi" : "kPa"
        return """
        RSX Gauges logs, exported \(ISO8601DateFormatter().string(from: now))
        Car: 2003 Acura RSX, ISO 9141-2 (K-line), via an OBDLink CX (BLE).
        Supported Mode 01 PIDs on the RSX: 01 03 04 05 06 07 0B 0C 0D 0E 0F 11 13 15 1C 34.

        One session per file, named by start time (local time, yyyy-MM-dd-HHmmss).

        raw/*.log  Every command and reply exchanged with the adapter, one per line:
                     <ISO 8601 UTC time> > <command sent>
                     <ISO 8601 UTC time> < <reply, \\r escaped>
                     <ISO 8601 UTC time> # <note: protocol, supported PIDs, bus gap, car, errors>
                   Requests end in a response-count digit (e.g. 01051 = PID 05, expect 1 reply).
        csv/*.csv  Readings decoded from that log: timestamp,pid,name,value,unit,raw
                   Values in display units (\(temp), \(speed), \(pressure)); raw = reply data bytes in hex.
                   pid "ATRV" = battery voltage measured by the adapter.

        Sessions:
        \(index.joined(separator: "\n"))
        """
    }
}
