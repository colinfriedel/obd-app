import AudioToolbox
import Combine
import DipstickDesign
import Foundation
import OBDKit
import UIKit

/// One item's alert setup, in native units (°C, V, %).
struct ItemAlertConfig: Codable, Equatable {
    var enabled: Bool
    var thresholds: AlertThresholds
    /// Seconds out of range before the alert fires.
    var minDuration: TimeInterval
}

struct AlertPreferences: Codable, Equatable {
    var rules: [String: ItemAlertConfig] = AlertCenter.defaultRules
    var haptics = true
    var sound = false
}

/// A banner on screen: an item out of range, or data stale / adapter disconnected.
struct AlertBannerModel: Identifiable, Equatable {
    let id: String
    let level: AlertLevel
    let icon: String
    let title: String
    let detail: String
}

struct AlertRecord: Codable, Identifiable, Equatable {
    var id = UUID()
    let date: Date
    let title: String
    let detail: String
    let level: AlertLevel
}

/// Watches the live values once a second and raises alerts (spec 3.4), keeps the history,
/// and runs the Threshold Helper: steady-state readings once the engine is warm, learned
/// only from the real car, never demo data.
@MainActor
final class AlertCenter: ObservableObject {
    /// Items that can have thresholds. Short-term trim, O2 and the rest are display only.
    static let alertableItems: [GaugeItem] = [.coolant, .battery, .longTermTrim]
    /// Items the Helper learns (alertable items plus intake air for reference).
    static let learnedItems: [GaugeItem] = [.coolant, .battery, .longTermTrim, .intakeAir]

    /// Agreed with Colin from his Nov 27, 2026 drive (coolant peak 197.6 °F, LTFT about −2 %)
    /// and the service manual charging range (13.9-15.1 V).
    static let defaultRules: [String: ItemAlertConfig] = [
        GaugeItem.coolant.id: ItemAlertConfig(enabled: true, thresholds: AlertThresholds(amberHigh: 100, redHigh: 105), minDuration: 10),
        GaugeItem.battery.id: ItemAlertConfig(enabled: true, thresholds: AlertThresholds(redLow: 12.8, amberLow: 13.2, amberHigh: 14.8, redHigh: 15.0), minDuration: 30),
        GaugeItem.longTermTrim.id: ItemAlertConfig(enabled: true, thresholds: AlertThresholds(redLow: -15, amberLow: -10, amberHigh: 10, redHigh: 15), minDuration: 30),
    ]

    /// Engine counts as warm for the Helper from 80 °C (176 °F), the manual's "warmed up".
    static let warmCoolant = 80.0

    @Published var prefs: AlertPreferences { didSet { applyRules(); savePrefs() } }
    @Published private(set) var banners: [AlertBannerModel] = []
    @Published private(set) var history: [AlertRecord] = []
    @Published private(set) var learner = NormalRangeLearner<String>()

    private let store: GaugeStore
    private let settings: AppSettings
    private var engine = AlertEngine<GaugeItem>()
    private var acknowledged: [String: AlertLevel] = [:]
    private var staleSince: Date?
    private var wasConnected = false
    private var disconnectedSince: Date?
    private var lastLearn = Date.distantPast
    private var lastLearnerSave = Date()
    private var ticker: AnyCancellable?
    private let defaults: UserDefaults

    private static let prefsKey = "alerts.v1"
    private static let historyKey = "alertHistory.v1"
    private static let historyLimit = 200
    private static var learnerURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("threshold-helper.json")
    }

    init(store: GaugeStore, settings: AppSettings, defaults: UserDefaults = .standard) {
        self.store = store
        self.settings = settings
        self.defaults = defaults
        prefs = (defaults.data(forKey: Self.prefsKey)).flatMap { try? JSONDecoder().decode(AlertPreferences.self, from: $0) } ?? AlertPreferences()
        history = (defaults.data(forKey: Self.historyKey)).flatMap { try? JSONDecoder().decode([AlertRecord].self, from: $0) } ?? []
        if let data = try? Data(contentsOf: Self.learnerURL),
           let saved = try? JSONDecoder().decode(NormalRangeLearner<String>.self, from: data) {
            learner = saved
        }
        applyRules()
        ticker = Timer.publish(every: 1, on: .main, in: .common).autoconnect()
            .sink { [weak self] date in self?.tick(date) }
    }

    // MARK: Rules

    func config(_ item: GaugeItem) -> ItemAlertConfig? { prefs.rules[item.id] }

    func setConfig(_ config: ItemAlertConfig, for item: GaugeItem) { prefs.rules[item.id] = config }

    /// Zones to draw on gauges, in display units. Empty when the item's alert is off.
    func zones(_ item: GaugeItem, units: UnitPreferences) -> GaugeZones {
        guard let c = config(item), c.enabled else { return .none }
        let t = c.thresholds
        return GaugeZones(redLow: t.redLow, amberLow: t.amberLow, amberHigh: t.amberHigh, redHigh: t.redHigh)
            .mapped { item.display($0, units).value }
    }

    /// Current level for tile borders (the active alert, if any).
    func level(_ item: GaugeItem) -> GaugeZones.Level {
        switch engine.active[item]?.level {
        case .alert: .alert
        case .caution: .caution
        default: .normal
        }
    }

    private func applyRules() {
        var rules: [GaugeItem: AlertEngine<GaugeItem>.Rule] = [:]
        for item in Self.alertableItems {
            guard let c = prefs.rules[item.id], c.enabled, !c.thresholds.isEmpty else { continue }
            rules[item] = .init(thresholds: c.thresholds, minDuration: c.minDuration,
                                requiresEngineRunning: item == .battery)
        }
        engine.setRules(rules)
        // Keep alert items and RPM (battery rule: engine running?) and coolant (Helper: warm?)
        // polled whatever screen is up. Slow rates: the screens ask for faster ones when shown.
        var requests: [PollRequest] = [PollRequest(key: .pid(0x05), rate: 0.2), PollRequest(key: .pid(0x0C), rate: 0.3)]
        if rules[.longTermTrim] != nil { requests.append(PollRequest(key: .pid(0x07), rate: 0.3)) }
        store.setBackgroundRequests(requests, for: "alerts")
        refreshBanners()
    }

    private func savePrefs() {
        if let data = try? JSONEncoder().encode(prefs) { defaults.set(data, forKey: Self.prefsKey) }
    }

    // MARK: Threshold Helper

    func summary(_ item: GaugeItem) -> NormalRangeLearner<String>.Summary? { learner.summary(item.id) }

    /// Suggested amber/red values from the learned normal band (native units):
    /// amber a bit outside it, red well outside it.
    static func suggestion(for item: GaugeItem, from s: NormalRangeLearner<String>.Summary) -> AlertThresholds {
        func r(_ v: Double, _ step: Double) -> Double { (v / step).rounded() * step }
        switch item {
        case .coolant:
            // Spec: normal peak + ~10 °F amber, + ~20 °F red (5.6 / 11.1 °C).
            return AlertThresholds(amberHigh: r(s.high + 5.6, 0.5), redHigh: r(s.high + 11.1, 0.5))
        case .battery:
            return AlertThresholds(redLow: r(s.low - 0.8, 0.1), amberLow: r(s.low - 0.4, 0.1),
                                   amberHigh: r(s.high + 0.3, 0.1), redHigh: r(s.high + 0.5, 0.1))
        case .longTermTrim:
            let spread = max(abs(s.low), abs(s.high))
            let amber = r(max(10, spread + 6), 1), red = r(max(15, spread + 11), 1)
            return AlertThresholds(redLow: -red, amberLow: -amber, amberHigh: amber, redHigh: red)
        default:
            let w = max(s.high - s.low, 1)
            return AlertThresholds(redLow: s.low - w, amberLow: s.low - w / 2, amberHigh: s.high + w / 2, redHigh: s.high + w)
        }
    }

    // MARK: Evaluation

    private var engineRunning: Bool? {
        guard let rpm = store.number(.rpm), !store.isStale(.rpm) else { return nil }
        return rpm > 300
    }

    private func tick(_ now: Date) {
        let running = engineRunning
        for item in engine.rules.keys {
            let events = engine.update(item, value: store.number(item), stale: store.isStale(item),
                                       engineRunning: running, at: now)
            for event in events { handle(event, item: item) }
        }
        trackConnection(now)
        learn(now, running: running)
        refreshBanners()
    }

    private func handle(_ event: AlertEngine<GaugeItem>.Event, item: GaugeItem) {
        guard case .raised(let a) = event else { return }
        record(banner(for: a))
        notify(a.level)
    }

    private func trackConnection(_ now: Date) {
        switch store.state {
        case .connected:
            wasConnected = true
            staleSince = nil
            disconnectedSince = nil
        case .stale:
            if staleSince == nil { staleSince = now }
        case .disconnected, .searching, .waitingForECU, .connecting:
            staleSince = nil
            if wasConnected, disconnectedSince == nil {
                disconnectedSince = now
                let b = disconnectedBanner
                record(b)
                notify(.alert)
            }
        case .idle:
            wasConnected = false
            staleSince = nil
            disconnectedSince = nil
        }
    }

    private func learn(_ now: Date, running: Bool?) {
        guard now.timeIntervalSince(lastLearn) >= learner.sampleInterval,
              !store.isSimulated, !store.isGuestCar, store.isLive, running == true,
              let coolant = store.number(.coolant), !store.isStale(.coolant), coolant >= Self.warmCoolant else { return }
        lastLearn = now
        for item in Self.learnedItems {
            if let v = store.number(item), !store.isStale(item) { learner.add(item.id, v) }
        }
        if now.timeIntervalSince(lastLearnerSave) > 60 { saveLearner(); lastLearnerSave = now }
    }

    func saveLearner() {
        if let data = try? JSONEncoder().encode(learner) { try? data.write(to: Self.learnerURL, options: .atomic) }
    }

    func resetLearner() {
        learner.reset()
        saveLearner()
    }

    // MARK: Banners

    private var disconnectedBanner: AlertBannerModel {
        AlertBannerModel(id: "disconnected", level: .alert, icon: "bolt.horizontal.circle",
                         title: "Adapter disconnected", detail: "Reconnecting. Gauges show the last values, dimmed.")
    }

    private func banner(for a: AlertEngine<GaugeItem>.Active) -> AlertBannerModel {
        let units = settings.units
        let item = a.key
        let value = item.text(native: a.value, units) + " " + item.unitSymbol(units)
        let word: String
        switch item {
        case .coolant: word = a.direction == .high ? "Coolant hot" : "Coolant low"
        case .battery: word = a.direction == .high ? "Battery voltage high" : "Battery voltage low"
        case .longTermTrim: word = a.direction == .high ? "Fuel trim adding fuel" : "Fuel trim removing fuel"
        default: word = item.name + (a.direction == .high ? " high" : " low")
        }
        return AlertBannerModel(id: item.id, level: a.level,
                                icon: a.level == .alert ? "exclamationmark.octagon.fill" : "exclamationmark.triangle.fill",
                                title: word, detail: value)
    }

    private func refreshBanners() {
        var list: [AlertBannerModel] = engine.active.values
            .sorted { ($0.level, $0.since) > ($1.level, $1.since) }
            .map(banner(for:))
        if disconnectedSince != nil { list.insert(disconnectedBanner, at: 0) }
        if let s = staleSince, Date().timeIntervalSince(s) >= 5 {
            list.append(AlertBannerModel(id: "stale", level: .caution, icon: "clock",
                                         title: "Data stale", detail: "The car stopped answering for a few seconds."))
        }
        // Drop acknowledgements for alerts that cleared; keep hiding acknowledged ones unless they escalate.
        acknowledged = acknowledged.filter { id, _ in list.contains { $0.id == id } }
        let visible = list.filter { b in acknowledged[b.id].map { b.level > $0 } ?? true }
        if visible != banners { banners = visible }
    }

    /// Hides a banner until it clears or gets worse.
    func acknowledge(_ banner: AlertBannerModel) {
        acknowledged[banner.id] = banner.level
        refreshBanners()
    }

    private func record(_ b: AlertBannerModel) {
        history.insert(AlertRecord(date: Date(), title: b.title, detail: b.detail, level: b.level), at: 0)
        if history.count > Self.historyLimit { history.removeLast(history.count - Self.historyLimit) }
        if let data = try? JSONEncoder().encode(history) { defaults.set(data, forKey: Self.historyKey) }
    }

    func clearHistory() {
        history = []
        defaults.removeObject(forKey: Self.historyKey)
    }

    private func notify(_ level: AlertLevel) {
        if prefs.haptics {
            UINotificationFeedbackGenerator().notificationOccurred(level == .alert ? .error : .warning)
        }
        if prefs.sound { AudioServicesPlaySystemSound(1005) }
    }
}
