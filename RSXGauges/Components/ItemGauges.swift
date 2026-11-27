import DipstickDesign
import OBDKit
import SwiftUI

/// Dial scale for an item in display units: range, numeral spacing, numeral text, caption.
struct DialSpec {
    let range: ClosedRange<Double>
    let majorStep: Double
    let numeral: (Double) -> String
    let caption: String
    var minorTicksPerMajor = 4

    static func big(for item: GaugeItem, prefs: UnitPreferences) -> DialSpec {
        let unit = item.unitSymbol(prefs)
        switch item {
        case .coolant where prefs.temperature == .fahrenheit:
            // Numerals in tens, like the tach's "x1000 r/min".
            return DialSpec(range: 100...260, majorStep: 20, numeral: { String(Int($0 / 10)) }, caption: "×10 °F")
        case .coolant:
            return DialSpec(range: 40...130, majorStep: 10, numeral: { String(Int($0 / 10)) }, caption: "×10 °C")
        case .battery:
            return DialSpec(range: 8...16, majorStep: 1, numeral: { String(Int($0)) }, caption: "VOLTS")
        case .rpm:
            return DialSpec(range: 0...8000, majorStep: 1000, numeral: { String(Int($0 / 1000)) }, caption: "x1000 r/min")
        case .speed where prefs.speed == .milesPerHour:
            return DialSpec(range: 0...140, majorStep: 20, numeral: { String(Int($0)) }, caption: "mph")
        case .shortTermTrim, .longTermTrim:
            return DialSpec(range: -25...25, majorStep: 5, numeral: { String(Int($0)) }, caption: "% TRIM")
        default:
            let r = item.displayRange(prefs)
            let step = niceStep((r.upperBound - r.lowerBound) / 8)
            let lo = (r.lowerBound / step).rounded(.down) * step
            let hi = (r.upperBound / step).rounded(.up) * step
            let decimals = step < 1 ? (step < 0.1 ? 2 : 1) : 0
            return DialSpec(range: lo...hi, majorStep: step,
                            numeral: { String(format: "%.\(decimals)f", $0) }, caption: unit.uppercased())
        }
    }

    /// Range for the small quarter-arc gauges.
    static func smallRange(for item: GaugeItem, prefs: UnitPreferences) -> ClosedRange<Double> {
        switch item {
        case .intakeAir: prefs.temperature == .fahrenheit ? 20...140 : -10...60
        case .coolant: prefs.temperature == .fahrenheit ? 100...260 : 40...130
        case .shortTermTrim, .longTermTrim: -25...25
        case .battery: 10...16
        default: item.displayRange(prefs)
        }
    }

    static func smallLabels(for item: GaugeItem) -> (low: String, high: String, icon: String) {
        switch item {
        case .intakeAir, .coolant: ("C", "H", "thermometer.medium")
        case .shortTermTrim, .longTermTrim: ("−", "+", "fuelpump")
        case .battery: ("−", "+", "minus.plus.batteryblock")
        case .throttle, .load: ("0", "%", "speedometer")
        default: ("", "", "gauge.with.dots.needle.33percent")
        }
    }

    private static func niceStep(_ raw: Double) -> Double {
        guard raw > 0 else { return 1 }
        let mag = pow(10, floor(log10(raw)))
        let n = raw / mag
        let nice: Double = n <= 1 ? 1 : n <= 2 ? 2 : n <= 2.5 ? 2.5 : n <= 5 ? 5 : 10
        return nice * mag
    }
}

/// Dipstick-theme arc gauge for an item.
struct ItemArcGauge: View {
    let value: ItemValue
    var size: CGFloat = 160
    /// Value arc held at the bottom of the range (startup animation).
    var atRest = false

    var body: some View {
        // Same working range as the Cluster dials (e.g. coolant 100-260 °F), not the sensor's full span.
        let range = DialSpec.big(for: value.item, prefs: value.prefs).range
        ArcGauge(value: atRest && value.number != nil ? range.lowerBound : value.number, range: range,
                 valueText: value.text ?? "--",
                 label: value.item.label, unit: value.unit, zones: value.zones, size: size, isStale: value.isStale,
                 accessibilityText: value.accessibilityText)
    }
}

/// Cluster-theme big dial for an item.
struct ItemClusterDial: View {
    let value: ItemValue
    var size: CGFloat
    var glow: Bool
    /// Needle held at rest (startup animation).
    var atRest = false

    var body: some View {
        let spec = DialSpec.big(for: value.item, prefs: value.prefs)
        ClusterDial(value: value.number, range: spec.range, majorStep: spec.majorStep,
                    minorTicksPerMajor: spec.minorTicksPerMajor, numeral: spec.numeral,
                    label: value.item.label, caption: spec.caption, readoutText: value.text,
                    readoutUnit: value.unit, zones: value.zones, size: size, glow: glow, isStale: value.isStale,
                    needleFraction: atRest ? 0 : nil, accessibilityText: value.accessibilityText)
    }
}

/// Cluster-theme small gauge for an item.
struct ItemClusterMini: View {
    let value: ItemValue
    let side: ClusterMiniGauge.Side
    var width: CGFloat
    var glow: Bool

    var body: some View {
        let labels = DialSpec.smallLabels(for: value.item)
        ClusterMiniGauge(value: value.number, range: DialSpec.smallRange(for: value.item, prefs: value.prefs),
                         lowLabel: labels.low, highLabel: labels.high, icon: labels.icon, side: side,
                         label: value.item.label, readoutText: value.text, readoutUnit: value.unit,
                         zones: value.zones, width: width, glow: glow, isStale: value.isStale,
                         accessibilityText: value.accessibilityText)
    }
}

/// A Live/Drive tile for an item in the chosen style.
struct ItemTile: View {
    let value: ItemValue
    var style: TileStyle = .tile
    var showsRate = false
    var now: Date = Date()
    var height: CGFloat = 92
    var valueSize: CGFloat = 30

    var body: some View {
        switch style {
        case .tile:
            LiveReadoutTile(label: value.item.label, valueText: value.text, unit: value.unit,
                            isStale: value.isStale, alert: value.alertLevel, footnote: showsRate ? value.rateText : nil,
                            height: height, size: valueSize, accessibilityText: value.accessibilityText)
        case .sparkline:
            SparklineTile(label: value.item.label, valueText: value.text, unit: value.unit, points: value.points,
                          now: now, isStale: value.isStale, alert: value.alertLevel, footnote: showsRate ? value.rateText : nil,
                          height: height, accessibilityText: value.accessibilityText)
        case .arc:
            VStack(spacing: 4) {
                ItemArcGauge(value: value, size: 140)
                if showsRate, let rate = value.rateText {
                    Text(rate).font(.readout(10, relativeTo: .caption2)).foregroundStyle(Theme.faint)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 170)
            .padding(.vertical, 6)
            .panel(radius: Theme.Radius.tile)
        }
    }
}
