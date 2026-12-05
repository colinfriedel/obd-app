import Foundation

/// What the Lock Screen range widget shows, written by the app to the shared App Group
/// container and read by the widget extension. Pre-formatted in display units, so the
/// extension needs no fuel code.
nonisolated struct RangeSnapshot: Codable, Equatable, Sendable {
    /// Whole miles or kilometers ("147"); nil before there's a full fill-up to count from.
    var rangeText: String?
    var unit: String
    /// Range as a share of a full tank's, 0...1.
    var fraction: Double
    /// In the last 50 miles.
    var isLow: Bool
    var updated: Date

    static let appGroup = "group.com.colinfriedel.Dipstick"
    static let fileName = "rsx-gauges-range.json"
    /// WidgetKit kind of the range widget.
    static let widgetKind = "RangeWidget"
    /// Opens the Drive screen.
    static let driveURL = URL(string: "rsxgauges://drive")!

    static var url: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup)?
            .appendingPathComponent(fileName)
    }

    static func read() -> RangeSnapshot? {
        guard let url, let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(RangeSnapshot.self, from: data)
    }

    @discardableResult
    func write() -> Bool {
        guard let url = Self.url else { return false }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(self) else { return false }
        // Readable on the Lock Screen while the phone is locked.
        return (try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])) != nil
    }
}
