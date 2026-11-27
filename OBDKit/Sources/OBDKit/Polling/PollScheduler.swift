import Foundation

/// Something the poller fetches repeatedly.
public enum PollKey: Hashable, Sendable, CustomStringConvertible {
    /// A Mode 01 PID (uses K-line bandwidth).
    case pid(UInt8)
    /// `ATRV`, measured by the adapter. Costs no K-line bandwidth.
    case batteryVoltage

    public var usesBus: Bool {
        if case .pid = self { return true }
        return false
    }

    public var description: String {
        switch self {
        case .pid(let p): return String(format: "PID %02X", p)
        case .batteryVoltage: return "ATRV"
        }
    }
}

/// A request to poll `key` at a nominal `rate` (requests per second).
public struct PollRequest: Hashable, Sendable {
    public let key: PollKey
    public let rate: Double

    public init(key: PollKey, rate: Double) {
        self.key = key
        self.rate = max(0.01, rate)
    }

    public init(pid: PIDDefinition, pollClass: PollClass? = nil) {
        self.init(key: .pid(pid.code), rate: (pollClass ?? pid.pollClass).nominalRate)
    }

    /// Battery voltage on its own timer (every 2 s by default).
    public static func battery(every seconds: Double = 2) -> PollRequest {
        PollRequest(key: .batteryVoltage, rate: 1 / seconds)
    }
}

/// "5 of ~7 requests/sec": what the Live screen's budget meter shows.
public struct PollBudget: Sendable, Equatable {
    /// Sum of nominal rates of bus items.
    public let requested: Double
    /// Estimated bus capacity, learned from response times.
    public let capacity: Double
    public var isOverBudget: Bool { requested > capacity }
    public var utilization: Double { capacity > 0 ? requested / capacity : 0 }
}

/// Decides what to poll next. Pure and clock-free so it can be unit tested.
///
/// Bus items share the bus by stride scheduling: each poll advances the item's
/// virtual time by `1 / rate`, and the item with the lowest virtual time goes next.
/// The bus never idles; spare capacity speeds everything up in proportion and a
/// shortage slows everything down in proportion, so a 1.5/s item always gets 7.5x
/// the updates of a 0.2/s item. Non-bus items (ATRV) run on their own timer and
/// jump the queue only when due.
public struct PollScheduler: Sendable {
    struct Entry: Sendable {
        var rate: Double
        var order: Int
        var addedAt: TimeInterval?
        var lastPolled: TimeInterval?
        /// Stride-scheduling virtual time.
        var pass: Double = 0
        var completions: [TimeInterval] = []
    }

    /// Initial bus capacity guess (K-line: ~6-8 requests per second total).
    public static let defaultCapacity: Double = 7
    public static let rateWindow: TimeInterval = 5

    private var entries: [PollKey: Entry] = [:]
    private var latencyAverage: Double?
    public private(set) var capacity: Double

    public init(capacity: Double = PollScheduler.defaultCapacity) {
        self.capacity = capacity
    }

    public var keys: [PollKey] { entries.sorted { $0.value.order < $1.value.order }.map(\.key) }
    public var hasBusItems: Bool { entries.keys.contains { $0.usesBus } }

    /// Replaces the request list, keeping history for items that stay.
    public mutating func setRequests(_ requests: [PollRequest]) {
        var next: [PollKey: Entry] = [:]
        // New items start at the current virtual time so they neither starve nor get starved.
        let currentPass = entries.filter { $0.key.usesBus }.map(\.value.pass).min() ?? 0
        for (i, r) in requests.enumerated() {
            var e = entries[r.key] ?? Entry(rate: r.rate, order: i, pass: currentPass)
            e.rate = r.rate
            e.order = i
            next[r.key] = e
        }
        entries = next
    }

    public mutating func remove(_ key: PollKey) { entries[key] = nil }

    public var budget: PollBudget {
        PollBudget(requested: entries.filter { $0.key.usesBus }.map(\.value.rate).reduce(0, +), capacity: capacity)
    }

    /// Whether adding `request` would push the requested load over capacity.
    public func wouldExceedBudget(adding request: PollRequest) -> Bool {
        guard request.key.usesBus, entries[request.key] == nil else { return false }
        return budget.requested + request.rate > capacity
    }

    /// The next item to poll, or nil if nothing is due (only possible when there are no bus items).
    public func next(now: TimeInterval) -> PollKey? {
        // Off-bus items first, but only when due.
        for (key, e) in entries where !key.usesBus {
            guard let last = e.lastPolled else { return key }
            if now - last >= 1 / e.rate { return key }
        }
        // Lowest virtual time wins; ties go to never-polled items, then list order.
        let bus = entries.filter { $0.key.usesBus }
        return bus.min { l, r in
            if l.value.pass != r.value.pass { return l.value.pass < r.value.pass }
            if (l.value.lastPolled == nil) != (r.value.lastPolled == nil) { return l.value.lastPolled == nil }
            return l.value.order < r.value.order
        }?.key
    }

    /// Seconds until the next off-bus item is due (used when there are no bus items).
    public func delayUntilNextDue(now: TimeInterval) -> TimeInterval? {
        entries.filter { !$0.key.usesBus }.map { _, e in
            guard let last = e.lastPolled else { return 0 }
            return max(0, last + 1 / e.rate - now)
        }.min()
    }

    /// Records a finished request (successful or not) so the item goes to the back of the line.
    /// Successful bus requests also update the capacity estimate from their latency.
    public mutating func record(_ key: PollKey, at now: TimeInterval, latency: TimeInterval?, success: Bool) {
        guard var e = entries[key] else { return }
        if e.addedAt == nil { e.addedAt = now - (latency ?? 0) }
        e.lastPolled = now
        if key.usesBus { e.pass += 1 / e.rate }
        if success {
            e.completions.append(now)
            e.completions.removeAll { $0 < now - Self.rateWindow }
        }
        entries[key] = e

        if success, key.usesBus, let latency, latency > 0 {
            latencyAverage = latencyAverage.map { $0 * 0.9 + latency * 0.1 } ?? latency
            if let avg = latencyAverage { capacity = min(20, max(1, 1 / avg)) }
        }
    }

    /// Actual successful updates per second over the last few seconds.
    public func measuredRate(for key: PollKey, now: TimeInterval) -> Double {
        guard let e = entries[key], let added = e.addedAt else { return 0 }
        let window = min(Self.rateWindow, now - added)
        guard window >= 0.5 else { return 0 }
        return Double(e.completions.filter { $0 >= now - window }.count) / window
    }

    public func measuredRates(now: TimeInterval) -> [PollKey: Double] {
        Dictionary(uniqueKeysWithValues: entries.keys.map { ($0, measuredRate(for: $0, now: now)) })
    }
}
