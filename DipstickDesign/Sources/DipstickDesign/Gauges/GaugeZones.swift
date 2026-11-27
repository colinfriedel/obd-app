//
//  GaugeZones.swift
//  DipstickDesign
//

import SwiftUI

/// Per-item amber/red bands, driven by the user's alert thresholds.
/// Empty by default: no gauge shows a warning color until thresholds are set.
nonisolated public struct GaugeZones: Equatable, Sendable, Codable {
    public var redLow: Double?
    public var amberLow: Double?
    public var amberHigh: Double?
    public var redHigh: Double?

    public init(redLow: Double? = nil, amberLow: Double? = nil, amberHigh: Double? = nil, redHigh: Double? = nil) {
        self.redLow = redLow
        self.amberLow = amberLow
        self.amberHigh = amberHigh
        self.redHigh = redHigh
    }

    public static let none = GaugeZones()

    public var isEmpty: Bool { redLow == nil && amberLow == nil && amberHigh == nil && redHigh == nil }

    public enum Level: Int, Sendable, Comparable {
        case normal, caution, alert
        public static func < (l: Level, r: Level) -> Bool { l.rawValue < r.rawValue }
    }

    public func level(for value: Double) -> Level {
        if let redLow, value <= redLow { return .alert }
        if let redHigh, value >= redHigh { return .alert }
        if let amberLow, value <= amberLow { return .caution }
        if let amberHigh, value >= amberHigh { return .caution }
        return .normal
    }

    /// Bands to draw on a dial, clipped to `range`. Red bands run at most `redSpan` (a fraction
    /// of the range) out from their threshold, like a tach redline, so a low red zone that covers
    /// most of the dial (e.g. battery 8-12.8 V) doesn't swamp it.
    public func bands(in range: ClosedRange<Double>, redSpan: Double = 1) -> [(ClosedRange<Double>, Level)] {
        let maxRed = (range.upperBound - range.lowerBound) * redSpan
        var result: [(ClosedRange<Double>, Level)] = []
        func add(_ lo: Double, _ hi: Double, _ level: Level) {
            let a = max(lo, range.lowerBound), b = min(hi, range.upperBound)
            if a < b { result.append((a...b, level)) }
        }
        if let redLow { add(max(range.lowerBound, redLow - maxRed), redLow, .alert) }
        if let amberLow { add(redLow ?? range.lowerBound, amberLow, .caution) }
        if let amberHigh { add(amberHigh, redHigh ?? range.upperBound, .caution) }
        if let redHigh { add(redHigh, min(range.upperBound, redHigh + maxRed), .alert) }
        return result
    }

    /// Returns zones with every bound passed through `transform` (e.g. native to display units).
    public func mapped(_ transform: (Double) -> Double) -> GaugeZones {
        GaugeZones(redLow: redLow.map(transform), amberLow: amberLow.map(transform),
                   amberHigh: amberHigh.map(transform), redHigh: redHigh.map(transform))
    }
}
