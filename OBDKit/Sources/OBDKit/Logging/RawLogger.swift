import Foundation

/// Logs every raw command and response, essential for the first real connection.
///
/// File format, one entry per line (control characters escaped so a response stays on one line):
/// ```
/// 2026-11-26T18:55:00.123Z > 0105
/// 2026-11-26T18:55:00.245Z < 41 05 7B\r\r
/// 2026-11-26T18:55:00.250Z # link dropped
/// ```
/// ``ScriptedResponder/replaying(log:)`` reads this format back for offline replay.
public actor RawLogger {
    public enum Direction: String, Sendable { case sent = ">", received = "<", note = "#" }

    public struct Entry: Sendable, Equatable {
        public let date: Date
        public let direction: Direction
        public let text: String
    }

    public nonisolated let fileURL: URL?
    private var handle: FileHandle?
    private var recent: [Entry] = []
    private let recentLimit: Int

    /// - Parameter fileURL: where to append; nil keeps entries in memory only.
    public init(fileURL: URL?, recentLimit: Int = 500) {
        self.fileURL = fileURL
        self.recentLimit = recentLimit
        if let fileURL {
            let fm = FileManager.default
            try? fm.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            if !fm.fileExists(atPath: fileURL.path) { fm.createFile(atPath: fileURL.path, contents: nil) }
            handle = try? FileHandle(forWritingTo: fileURL)
            _ = try? handle?.seekToEnd()
        }
    }

    /// A new log file in `directory`, named by date, e.g. `obd-2026-11-26-185500.log`.
    public static func session(in directory: URL, date: Date = Date()) -> RawLogger {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd-HHmmss"
        return RawLogger(fileURL: directory.appendingPathComponent("obd-\(f.string(from: date)).log"))
    }

    public func sent(_ text: String) { append(.sent, text) }
    public func received(_ text: String) { append(.received, text) }
    public func note(_ text: String) { append(.note, text) }

    public var recentEntries: [Entry] { recent }

    public func flush() { try? handle?.synchronize() }

    public func close() {
        try? handle?.close()
        handle = nil
    }

    private func append(_ direction: Direction, _ text: String) {
        let entry = Entry(date: Date(), direction: direction, text: text)
        recent.append(entry)
        if recent.count > recentLimit { recent.removeFirst(recent.count - recentLimit) }
        if let handle {
            let line = "\(Self.timestamp(entry.date)) \(direction.rawValue) \(Self.escape(text))\n"
            try? handle.write(contentsOf: Data(line.utf8))
        }
    }

    // MARK: Format

    nonisolated static func timestamp(_ date: Date) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.string(from: date)
    }

    nonisolated static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\r", with: "\\r")
            .replacingOccurrences(of: "\n", with: "\\n")
    }

    nonisolated static func unescape(_ s: String) -> String {
        var out = ""
        var it = s.makeIterator()
        while let c = it.next() {
            guard c == "\\", let n = it.next() else { out.append(c); continue }
            switch n {
            case "r": out.append("\r")
            case "n": out.append("\n")
            default: out.append(n)
            }
        }
        return out
    }

    /// Parses a log file back into entries. Unrecognized lines are skipped.
    public nonisolated static func parse(_ log: String) -> [Entry] {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var entries: [Entry] = []
        for line in log.split(separator: "\n", omittingEmptySubsequences: true) {
            let parts = line.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: false)
            guard parts.count >= 2,
                  let date = iso.date(from: String(parts[0])),
                  let direction = Direction(rawValue: String(parts[1])) else { continue }
            let text = parts.count > 2 ? unescape(String(parts[2])) : ""
            entries.append(Entry(date: date, direction: direction, text: text))
        }
        return entries
    }
}
