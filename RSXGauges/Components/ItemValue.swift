import DipstickDesign
import Foundation
import OBDKit

/// Everything a view needs to show one item, already converted to display units.
@MainActor
struct ItemValue {
    let item: GaugeItem
    let prefs: UnitPreferences
    let sample: GaugeStore.Sample?
    let isStale: Bool
    let rate: Double?
    let points: [SparkPoint]
    let trip: GaugeStore.TripStats?
    /// Alert bands in display units (empty when the item's alert is off) and the active level.
    var zones: GaugeZones = .none
    var alertLevel: GaugeZones.Level = .normal

    init(_ item: GaugeItem, store: GaugeStore, prefs: UnitPreferences, alerts: AlertCenter? = nil) {
        self.item = item
        self.prefs = prefs
        sample = store.sample(item)
        isStale = store.isStale(item)
        rate = store.rates[item]
        let convert = { (v: Double) in item.display(v, prefs).value }
        points = store.points(item).map { SparkPoint(time: $0.time, value: convert($0.value)) }
        trip = store.trip[item]
        if let alerts {
            zones = alerts.zones(item, units: prefs)
            alertLevel = alerts.level(item)
        }
    }

    /// Display-unit number for gauges.
    var number: Double? { sample?.number.map { item.display($0, prefs).value } }

    var unit: String {
        if case .fuelSystem = sample?.value { return "" }
        return item.unitSymbol(prefs)
    }

    /// Formatted value, or nil when there's no data yet.
    var text: String? {
        guard let sample else { return nil }
        switch sample.value {
        case .fuelSystem(let status): return status.system1.shortDescription
        case .text(let t): return t
        default: return sample.number.map { item.text(native: $0, prefs) }
        }
    }

    var accessibilityText: String {
        if case .fuelSystem(let status) = sample?.value {
            return "\(item.name), \(status.system1.description)"
        }
        return item.accessibilityText(valueText: text, prefs: prefs)
    }

    /// Measured refresh rate, e.g. "1.8/s".
    var rateText: String? {
        guard let rate, rate > 0 else { return nil }
        return String(format: rate >= 1 ? "%.1f/s" : "%.2f/s", rate)
    }

    func text(native: Double) -> String { item.text(native: native, prefs) }

    var displayRange: ClosedRange<Double> { item.displayRange(prefs) }
}
