import ActivityKit
import Combine
import DipstickDesign
import Foundation
import OBDKit
import UIKit

/// Runs the "RSX Gauges" Live Activity: Drive's two big dials, shown small on the CarPlay
/// Dashboard (iOS 26), the Lock Screen and the Dynamic Island.
///
/// Starts when a session goes live while the app is in front, or right away from the
/// "Start RSX Gauges" Shortcuts action (iOS only allows starting from the foreground or from
/// such an action). Updates every few seconds while values change, and ends a minute after
/// the car stops answering or when the setting is turned off.
@MainActor
final class LiveActivityController: ObservableObject {
    private let store: GaugeStore
    private let alerts: AlertCenter
    private let settings: AppSettings
    private let fuel: FuelTracker
    private var ticker: AnyCancellable?
    /// Last pushed state (typed as Any because the app still runs on iOS 16.0).
    private var lastStateBox: Any?
    private var lastPush = Date.distantPast
    private var notLiveSince: Date?
    /// When the Shortcuts action put the activity up, before the car answered.
    private var startedEarlyAt: Date?

    /// Minimum seconds between updates, and the longest gap (so the stale date keeps moving).
    private static let minInterval: TimeInterval = 3
    private static let maxInterval: TimeInterval = 30
    /// End the activity after this long without a live connection.
    private static let endAfter: TimeInterval = 60
    /// Started by the Shortcuts action: how long to wait for the car (CarPlay can connect
    /// before the engine is started).
    private static let waitForCarAfterEarlyStart: TimeInterval = 300

    init(store: GaugeStore, alerts: AlertCenter, settings: AppSettings, fuel: FuelTracker) {
        self.fuel = fuel
        self.store = store
        self.alerts = alerts
        self.settings = settings
        guard #available(iOS 16.2, *) else { return }
        ticker = Timer.publish(every: 1, on: .main, in: .common).autoconnect()
            .sink { [weak self] now in self?.tick(now) }
    }

    @available(iOS 16.1, *)
    private var lastState: GaugeActivityAttributes.ContentState? {
        get { lastStateBox as? GaugeActivityAttributes.ContentState }
        set { lastStateBox = newValue }
    }

    @available(iOS 16.2, *)
    private var current: Activity<GaugeActivityAttributes>? { Activity<GaugeActivityAttributes>.activities.first }

    @available(iOS 16.2, *)
    private func tick(_ now: Date) {
        guard settings.prefs.liveActivity, ActivityAuthorizationInfo().areActivitiesEnabled else {
            endAll()
            return
        }
        if store.isLive { notLiveSince = nil } else if notLiveSince == nil { notLiveSince = now }

        setDemand(current != nil)
        guard let activity = current else {
            // Start only from the foreground with a live session.
            if store.isLive, UIApplication.shared.applicationState == .active { start(now) }
            return
        }
        if store.isLive { startedEarlyAt = nil }
        let waiting = startedEarlyAt.map { now.timeIntervalSince($0) < Self.waitForCarAfterEarlyStart } ?? false
        if !waiting, let since = notLiveSince, now.timeIntervalSince(since) > Self.endAfter {
            endAll()
            return
        }
        let state = makeState()
        let elapsed = now.timeIntervalSince(lastPush)
        let alertChanged = state.alertTitle != lastState?.alertTitle || state.alertLevel != lastState?.alertLevel
        guard alertChanged || (state != lastState && elapsed >= Self.minInterval) || elapsed >= Self.maxInterval else { return }
        lastState = state
        lastPush = now
        let content = ActivityContent(state: state, staleDate: now.addingTimeInterval(Self.maxInterval + 15))
        let id = activity.id
        Task { await Self.push(content, to: id) }
    }

    /// From the Shortcuts action: put the activity up now, before the car answers, while iOS
    /// allows it.
    func startNow() {
        guard #available(iOS 16.2, *), settings.prefs.liveActivity,
              ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let now = Date()
        if current == nil { start(now) }
        if current != nil, !store.isLive { startedEarlyAt = now }
    }

    /// From the Shortcuts action: take the activity down now. It comes back with the next
    /// live session in the foreground, or the next "Start RSX Gauges".
    func stopNow() {
        guard #available(iOS 16.2, *) else { return }
        endAll()
    }

    @available(iOS 16.2, *)
    private func start(_ now: Date) {
        let state = makeState()
        do {
            _ = try Activity.request(
                attributes: GaugeActivityAttributes(startedAt: now),
                content: ActivityContent(state: state, staleDate: now.addingTimeInterval(Self.maxInterval + 15)),
                pushType: nil)
            lastState = state
            lastPush = now
        } catch {
            // Not allowed right now (e.g. the user turned Live Activities off); try again later.
        }
    }

    /// The tile's bottom row is gas and range once there's an estimate.
    private var showsFuel: Bool { tileFuel != nil }
    private var tileFuel: FuelLeft? { FuelLeft(fuel.tank, units: settings.units, isGuest: store.isGuestCar) }

    /// Keeps the tile's readings polled whatever screen is up (or with the app in the
    /// background). While Drive is showing, its own demand covers them.
    private var demanding = false
    private func setDemand(_ on: Bool) {
        let slots = settings.prefs.drive
        // Gas and range come from the fuel tracker, so the small slots needn't be polled for them.
        let items = showsFuel ? [slots.bigLeft, slots.bigRight] : slots.all
        if on {
            if !demanding || items != demandedItems { store.setDemand(items, for: "liveActivity") }
            demandedItems = items
        } else if demanding {
            store.clearDemand(for: "liveActivity")
        }
        demanding = on
    }
    private var demandedItems: [GaugeItem] = []

    @available(iOS 16.2, *)
    private func endAll() {
        setDemand(false)
        lastState = nil
        notLiveSince = nil
        startedEarlyAt = nil
        guard !Activity<GaugeActivityAttributes>.activities.isEmpty else { return }
        Task { await Self.endActivities() }
    }

    // Activity isn't Sendable, so look it up inside nonisolated helpers instead of passing it.
    @available(iOS 16.2, *)
    nonisolated private static func push(_ content: ActivityContent<GaugeActivityAttributes.ContentState>, to id: String) async {
        for activity in Activity<GaugeActivityAttributes>.activities where activity.id == id {
            await activity.update(content)
        }
    }

    @available(iOS 16.2, *)
    nonisolated private static func endActivities() async {
        for activity in Activity<GaugeActivityAttributes>.activities {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
    }

    // MARK: State

    @available(iOS 16.1, *)
    private func makeState() -> GaugeActivityAttributes.ContentState {
        let slots = settings.prefs.drive
        let banner = alerts.banners.first
        return .init(left: dial(slots.bigLeft), right: dial(slots.bigRight),
                     extras: fuelDials ?? [dial(slots.smallLeft), dial(slots.smallRight)],
                     alertTitle: banner?.title,
                     alertLevel: banner.map { $0.level == .alert ? 2 : 1 } ?? 0,
                     isLive: store.isLive, isDemo: store.isSimulated)
    }

    /// Gas and range, empty to full, with a red end for the last 2 gallons and 50 miles.
    @available(iOS 16.1, *)
    private var fuelDials: [GaugeActivityAttributes.Dial]? {
        guard let left = tileFuel, let liters = fuel.tank.remainingLiters, let km = fuel.tank.rangeKm else { return nil }
        let lowLiters = 7.57, lowKm = 80.5
        let tank = fuel.tank
        let fullKm = max((tank.capacityLiters - tank.reserveLiters) / tank.litersPerKm, lowKm * 2)
        func dial(_ name: String, _ text: String, _ unit: String, _ value: Double, _ upper: Double, _ low: Double) -> GaugeActivityAttributes.Dial {
            // Whole percents, so the tile isn't redrawn for changes too small to see.
            .init(label: name, name: name, text: text, unit: unit, value: (value / upper * 100).rounded(), lower: 0, upper: 100,
                  redLow: low / upper * 100, level: value <= low ? 1 : 0)
        }
        return [dial("Gas", left.amountText, left.amountUnit, liters, tank.capacityLiters, lowLiters),
                dial("Range", left.rangeText, left.rangeUnit, km, fullKm, lowKm)]
    }

    @available(iOS 16.1, *)
    private func dial(_ item: GaugeItem) -> GaugeActivityAttributes.Dial {
        let units = settings.units
        let v = ItemValue(item, store: store, prefs: units, alerts: alerts)
        let range = DialSpec.big(for: item, prefs: units).range
        let z = v.zones
        let level: Int = switch v.alertLevel {
        case .alert: 2
        case .caution: 1
        default: 0
        }
        return .init(label: item.label, name: item.tileName, text: v.isStale ? nil : v.text, unit: v.unit,
                     value: v.isStale ? nil : v.number, lower: range.lowerBound, upper: range.upperBound,
                     amberLow: z.amberLow, redLow: z.redLow, amberHigh: z.amberHigh, redHigh: z.redHigh,
                     level: level)
    }
}
