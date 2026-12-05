import Combine
import Foundation
import OBDKit
import WidgetKit

/// Keeps the Lock Screen range widget current: writes what it shows whenever that changes,
/// and asks WidgetKit to redraw it. Redraws while driving are spaced out, because iOS
/// limits how often a widget can refresh in a day.
@MainActor
final class RangeWidgetController {
    private let fuel: FuelTracker
    private let settings: AppSettings
    private var last: RangeSnapshot?
    private var lastReload = Date.distantPast
    private var reloadPending = false
    private var subscriptions: Set<AnyCancellable> = []

    /// Shortest gap between redraws for ordinary changes (a mile less of range).
    private static let reloadSpacing: TimeInterval = 300
    /// Same as the CarPlay tile: red in the last 50 miles.
    static let lowKm = 80.5

    init(fuel: FuelTracker, settings: AppSettings) {
        self.fuel = fuel
        self.settings = settings
        last = RangeSnapshot.read()
        fuel.$tank
            .combineLatest(settings.$prefs.map(\.units).removeDuplicates())
            .sink { [weak self] tank, units in self?.update(tank, units) }
            .store(in: &subscriptions)
        Timer.publish(every: 60, on: .main, in: .common).autoconnect()
            .sink { [weak self] _ in self?.reloadIfDue() }
            .store(in: &subscriptions)
    }

    /// Redraws now if anything changed since the last redraw (the drive just ended).
    func flush() {
        if reloadPending { reload() }
    }

    private func update(_ tank: FuelTank, _ units: UnitPreferences) {
        let snapshot = Self.snapshot(tank, units: units, now: Date())
        guard snapshot.rangeText != last?.rangeText || snapshot.isLow != last?.isLow
                || snapshot.unit != last?.unit || abs(snapshot.fraction - (last?.fraction ?? -1)) >= 0.02 else { return }
        let big = last == nil || snapshot.isLow != last?.isLow || snapshot.unit != last?.unit
            || (snapshot.rangeText == nil) != (last?.rangeText == nil)
            || abs(snapshot.fraction - (last?.fraction ?? 0)) >= 0.1   // a fill-up
        guard snapshot.write() else { return }
        last = snapshot
        reloadPending = true
        if big { reload() } else { reloadIfDue() }
    }

    private func reloadIfDue() {
        if reloadPending, Date().timeIntervalSince(lastReload) >= Self.reloadSpacing { reload() }
    }

    private func reload() {
        WidgetCenter.shared.reloadTimelines(ofKind: RangeSnapshot.widgetKind)
        lastReload = Date()
        reloadPending = false
    }

    static func snapshot(_ tank: FuelTank, units: UnitPreferences, now: Date) -> RangeSnapshot {
        let u = FuelUnits(units)
        guard let km = tank.rangeKm else {
            return RangeSnapshot(rangeText: nil, unit: u.distance, fraction: 0, isLow: false, updated: now)
        }
        let fullKm = max((tank.capacityLiters - tank.reserveLiters) / tank.litersPerKm, lowKm * 2)
        return RangeSnapshot(rangeText: "\(Int(u.distance(km)))", unit: u.distance,
                             fraction: min(max(km / fullKm, 0), 1), isLow: km <= lowKm, updated: now)
    }
}
