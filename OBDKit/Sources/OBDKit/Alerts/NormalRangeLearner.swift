import Foundation

/// The Threshold Helper's memory (spec 3.4): what each item reads in steady state once the
/// engine is warm, kept across drives. The caller decides when a sample counts (engine warm,
/// live car data, not demo) and how often to add one.
public struct NormalRangeLearner<Key: Hashable & Codable & Sendable>: Sendable, Codable {
    public struct Summary: Sendable, Equatable {
        /// 2nd percentile, median and 98th percentile: the "normal band" without blips.
        public let low: Double
        public let typical: Double
        public let high: Double
        public let sampleCount: Int
        /// Approximate warm running time covered, from the sample count and interval.
        public let minutes: Double
    }

    /// Samples kept per item (the oldest drop off first).
    public var capacity: Int
    /// Seconds between samples; used for the minutes estimate.
    public var sampleInterval: TimeInterval
    private var samples: [Key: [Double]] = [:]

    public init(capacity: Int = 4000, sampleInterval: TimeInterval = 5) {
        self.capacity = capacity
        self.sampleInterval = sampleInterval
    }

    public mutating func add(_ key: Key, _ value: Double) {
        var list = samples[key, default: []]
        list.append(value)
        if list.count > capacity { list.removeFirst(list.count - capacity) }
        samples[key] = list
    }

    public mutating func reset(_ key: Key? = nil) {
        if let key { samples[key] = nil } else { samples = [:] }
    }

    public func count(_ key: Key) -> Int { samples[key]?.count ?? 0 }

    /// Nil until there are at least `minimumSamples` (default ~10 minutes at 5 s).
    public func summary(_ key: Key, minimumSamples: Int = 120) -> Summary? {
        guard let list = samples[key], list.count >= minimumSamples else { return nil }
        let sorted = list.sorted()
        func pct(_ p: Double) -> Double { sorted[min(sorted.count - 1, Int((Double(sorted.count - 1) * p).rounded()))] }
        return Summary(low: pct(0.02), typical: pct(0.5), high: pct(0.98), sampleCount: list.count,
                       minutes: Double(list.count) * sampleInterval / 60)
    }
}
