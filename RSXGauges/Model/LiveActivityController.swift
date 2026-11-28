import ActivityKit
import Combine
import DipstickDesign
import Foundation
import OBDKit
import UIKit

/// Runs the "RSX Gauges" Live Activity: Drive's two big dials, shown small on the CarPlay
/// Dashboard (iOS 26), the Lock Screen and the Dynamic Island.
///
/// Starts when a session goes live while the app is in front (iOS only allows starting from
/// the foreground), updates every few seconds while values change, and ends a minute after
/// the car stops answering or when the setting is turned off.
@MainActor
final class LiveActivityController: ObservableObject {
    private let store: GaugeStore
    private let alerts: AlertCenter
    private let settings: AppSettings
    private var ticker: AnyCancellable?
    /// Last pushed state (typed as Any because the app still runs on iOS 16.0).
    private var lastStateBox: Any?
    private var lastPush = Date.distantPast
    private var notLiveSince: Date?

    /// Minimum seconds between updates, and the longest gap (so the stale date keeps moving).
    private static let minInterval: TimeInterval = 3
    private static let maxInterval: TimeInterval = 30
    /// End the activity after this long without a live connection.
    private static let endAfter: TimeInterval = 60

    init(store: GaugeStore, alerts: AlertCenter, settings: AppSettings) {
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
        if let since = notLiveSince, now.timeIntervalSince(since) > Self.endAfter {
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

    /// Keeps the tile's four readings polled whatever screen is up (or with the app in the
    /// background). While Drive is showing, its own demand covers them.
    private var demanding = false
    private func setDemand(_ on: Bool) {
        let items = settings.prefs.drive.all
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
                     extras: [dial(slots.smallLeft), dial(slots.smallRight)],
                     alertTitle: banner?.title,
                     alertLevel: banner.map { $0.level == .alert ? 2 : 1 } ?? 0,
                     isLive: store.isLive, isDemo: store.isSimulated)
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
