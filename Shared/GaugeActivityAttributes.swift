import ActivityKit
import Foundation

/// The Live Activity that shows two small gauges on the CarPlay Dashboard (iOS 26+),
/// the Lock Screen and the Dynamic Island. Shared by the app and the widget extension.
/// Everything is pre-formatted in display units so the extension needs no OBD code.
@available(iOS 16.1, *)
nonisolated struct GaugeActivityAttributes: ActivityAttributes {
    nonisolated struct Dial: Codable, Hashable, Sendable {
        var label: String
        /// Sentence-case short name for the CarPlay tile ("LT trim").
        var name: String = ""
        /// Formatted value ("191"), nil when there's no data.
        var text: String?
        var unit: String
        /// Display-unit value and dial range.
        var value: Double?
        var lower: Double
        var upper: Double
        /// Alert bands in display units (nil = off).
        var amberLow: Double?
        var redLow: Double?
        var amberHigh: Double?
        var redHigh: Double?
        /// 0 normal, 1 caution, 2 alert.
        var level: Int

        func fraction(_ v: Double) -> Double {
            upper > lower ? min(max((v - lower) / (upper - lower), 0), 1) : 0
        }
    }

    nonisolated struct ContentState: Codable, Hashable, Sendable {
        var left: Dial
        var right: Dial
        /// Drive's two small slots, shown as text on the CarPlay tile.
        var extras: [Dial] = []
        /// The most important active alert ("COOLANT HOT"), if any.
        var alertTitle: String?
        var alertLevel: Int
        /// Connected and receiving fresh data.
        var isLive: Bool
        var isDemo: Bool
    }

    var startedAt: Date
}
