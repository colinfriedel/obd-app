import Foundation

public enum AlertLevel: Int, Sendable, Codable, Comparable {
    case normal, caution, alert
    public static func < (l: AlertLevel, r: AlertLevel) -> Bool { l.rawValue < r.rawValue }
}

public enum AlertDirection: String, Sendable, Codable { case high, low }

/// Amber (caution) and red (alert) bounds in native units. Any bound may be nil.
public struct AlertThresholds: Sendable, Codable, Equatable {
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

    public var isEmpty: Bool { redLow == nil && amberLow == nil && amberHigh == nil && redHigh == nil }

    public func level(for v: Double) -> (AlertLevel, AlertDirection?) {
        if let redHigh, v >= redHigh { return (.alert, .high) }
        if let redLow, v <= redLow { return (.alert, .low) }
        if let amberHigh, v >= amberHigh { return (.caution, .high) }
        if let amberLow, v <= amberLow { return (.caution, .low) }
        return (.normal, nil)
    }
}

/// Turns a stream of samples into alerts that don't cry wolf (spec 3.4): a value must stay
/// out of range for `minDuration` before an alert fires, and back in range for
/// `clearDuration` before it clears. Stale data freezes the state; rules that need the
/// engine running clear when it stops.
public struct AlertEngine<Key: Hashable & Sendable>: Sendable {
    public struct Rule: Sendable, Equatable {
        public var thresholds: AlertThresholds
        public var minDuration: TimeInterval
        public var requiresEngineRunning: Bool
        public init(thresholds: AlertThresholds, minDuration: TimeInterval = 10, requiresEngineRunning: Bool = false) {
            self.thresholds = thresholds
            self.minDuration = minDuration
            self.requiresEngineRunning = requiresEngineRunning
        }
    }

    public struct Active: Sendable, Equatable {
        public let key: Key
        public var level: AlertLevel
        public var direction: AlertDirection
        public var value: Double
        public let since: Date
    }

    public enum Event: Sendable, Equatable {
        /// A new alert, or an existing one escalating from caution to alert.
        case raised(Active)
        case cleared(Key, Date)
    }

    private struct Track: Sendable {
        var cautionSince: Date?
        var alertSince: Date?
        var normalSince: Date?
    }

    public var rules: [Key: Rule] = [:]
    public var clearDuration: TimeInterval = 5
    public private(set) var active: [Key: Active] = [:]
    private var tracks: [Key: Track] = [:]

    public init(rules: [Key: Rule] = [:]) { self.rules = rules }

    /// Replaces the rules. An item whose rule changed (or was removed) starts fresh: its
    /// alert clears and must re-qualify under the new thresholds.
    public mutating func setRules(_ new: [Key: Rule]) {
        let changed = Set(rules.keys).union(new.keys).filter { rules[$0] != new[$0] }
        rules = new
        for key in changed { active[key] = nil; tracks[key] = nil }
    }

    /// Feeds one sample. `value` nil or `stale` freezes the current state.
    public mutating func update(_ key: Key, value: Double?, stale: Bool = false,
                                engineRunning: Bool? = nil, at now: Date) -> [Event] {
        guard let rule = rules[key] else { return [] }
        if rule.requiresEngineRunning && engineRunning != true {
            tracks[key] = nil
            if active.removeValue(forKey: key) != nil { return [.cleared(key, now)] }
            return []
        }
        guard let value, !stale else { return [] }

        var t = tracks[key] ?? Track()
        let (level, direction) = rule.thresholds.level(for: value)
        var events: [Event] = []

        if level == .normal {
            t.cautionSince = nil
            t.alertSince = nil
            if t.normalSince == nil { t.normalSince = now }
            if active[key] != nil, now.timeIntervalSince(t.normalSince!) >= clearDuration {
                active[key] = nil
                events.append(.cleared(key, now))
            }
        } else {
            t.normalSince = nil
            if t.cautionSince == nil { t.cautionSince = now }
            if level == .alert { if t.alertSince == nil { t.alertSince = now } } else { t.alertSince = nil }

            var effective = AlertLevel.normal
            if let s = t.alertSince, now.timeIntervalSince(s) >= rule.minDuration { effective = .alert }
            else if let s = t.cautionSince, now.timeIntervalSince(s) >= rule.minDuration { effective = .caution }

            if effective > .normal, let direction {
                if var a = active[key] {
                    let escalated = effective > a.level
                    a.level = max(effective, level == .alert ? a.level : .caution)
                    a.direction = direction
                    a.value = value
                    active[key] = a
                    if escalated { events.append(.raised(a)) }
                } else {
                    let a = Active(key: key, level: effective, direction: direction, value: value, since: now)
                    active[key] = a
                    events.append(.raised(a))
                }
            } else if var a = active[key] {
                a.value = value
                active[key] = a
            }
        }
        tracks[key] = t
        return events
    }
}
