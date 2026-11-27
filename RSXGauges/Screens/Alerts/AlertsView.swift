import DipstickDesign
import OBDKit
import SwiftUI

/// Thresholds per item with the Threshold Helper's learned normal band, the always-on
/// alerts, notification options, and the history of alerts that fired.
struct AlertsView: View {
    @EnvironmentObject private var alerts: AlertCenter
    @EnvironmentObject private var settings: AppSettings
    @State private var editing: GaugeItem?
    @State private var confirmReset = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                ScreenHeader("Alerts")
                VStack(alignment: .leading, spacing: 8) {
                    SectionTitle("Thresholds")
                    ForEach(AlertCenter.alertableItems, id: \.self) { item in
                        ThresholdCard(item: item, onEdit: { editing = item })
                    }
                    Text("An alert fires only after the reading stays out of range for the set time, so blips and idle dips don't trigger it. Battery alerts only count with the engine running. Amber and red bands show on the gauges.")
                        .font(.dipstick(12, relativeTo: .caption)).foregroundStyle(Theme.faint)
                        .fixedSize(horizontal: false, vertical: true)
                }

                VStack(alignment: .leading, spacing: 8) {
                    SectionTitle("Always on")
                    VStack(spacing: 0) {
                        FormRow("Adapter disconnected", subtitle: "After it was connected") { StatusLine(status: .ok, text: "On") }
                        FormDivider()
                        FormRow("Data stale", subtitle: "No fresh data for 5 s") { StatusLine(status: .ok, text: "On") }
                    }
                    .panel()
                }

                VStack(alignment: .leading, spacing: 8) {
                    SectionTitle("When an alert fires")
                    VStack(spacing: 0) {
                        FormRow("Haptic") {
                            Toggle("Haptic", isOn: $alerts.prefs.haptics).labelsHidden().tint(Theme.accent)
                        }
                        FormDivider()
                        FormRow("Sound") {
                            Toggle("Sound", isOn: $alerts.prefs.sound).labelsHidden().tint(Theme.accent)
                        }
                    }
                    .panel()
                }

                historySection

                VStack(alignment: .leading, spacing: 8) {
                    SectionTitle("Threshold Helper")
                    Text("Learns what your RSX normally reads once the engine is warm (coolant at 176 °F / 80 °C or above, engine running), from the real car only, never demo mode. A sample every 5 s, kept across drives.")
                        .font(.dipstick(12, relativeTo: .caption)).foregroundStyle(Theme.faint)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Forget learned readings", role: .destructive) { confirmReset = true }
                        .buttonStyle(SmallControlButtonStyle(foreground: Theme.red))
                }
            }
            .padding(16)
        }
        .dipstickScreen()
        .sheet(item: $editing) { item in
            ThresholdEditor(item: item).environmentObject(alerts).environmentObject(settings)
        }
        .confirmationDialog("Forget everything the Threshold Helper learned?", isPresented: $confirmReset, titleVisibility: .visible) {
            Button("Forget learned readings", role: .destructive) { alerts.resetLearner() }
        }
    }

    @ViewBuilder private var historySection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle("History") {
                if !alerts.history.isEmpty {
                    Button("Clear") { alerts.clearHistory() }
                        .font(.dipstick(12, .semibold, relativeTo: .footnote))
                }
            }
            if alerts.history.isEmpty {
                Text("No alerts yet.").font(.dipstick(14, relativeTo: .body)).foregroundStyle(Theme.muted)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(alerts.history.prefix(50).enumerated()), id: \.element.id) { index, record in
                        if index > 0 { FormDivider() }
                        HStack(spacing: 10) {
                            Image(systemName: record.level == .alert ? "exclamationmark.octagon.fill" : "exclamationmark.triangle.fill")
                                .foregroundStyle(record.level == .alert ? Theme.red : Theme.amber)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(record.title).font(.dipstick(14, .semibold, relativeTo: .body)).foregroundStyle(Theme.text)
                                Text(record.detail).font(.dipstick(12, relativeTo: .caption)).foregroundStyle(Theme.muted)
                            }
                            Spacer()
                            Text(record.date.formatted(date: .abbreviated, time: .shortened))
                                .font(.readout(11, relativeTo: .caption2)).foregroundStyle(Theme.faint)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .accessibilityElement(children: .combine)
                    }
                }
                .panel()
            }
        }
    }
}

/// Formats native threshold values for display.
@MainActor
struct ThresholdText {
    let item: GaugeItem
    let units: UnitPreferences

    func value(_ native: Double?) -> String {
        guard let native else { return "off" }
        return item.text(native: native, units) + " " + item.unitSymbol(units)
    }

    func range(_ low: Double, _ high: Double) -> String {
        item.text(native: low, units) + " to " + item.text(native: high, units) + " " + item.unitSymbol(units)
    }
}

private struct ThresholdCard: View {
    @EnvironmentObject private var alerts: AlertCenter
    @EnvironmentObject private var settings: AppSettings
    let item: GaugeItem
    let onEdit: () -> Void

    private var config: ItemAlertConfig {
        alerts.config(item) ?? ItemAlertConfig(enabled: false, thresholds: AlertThresholds(), minDuration: 30)
    }

    var body: some View {
        let fmt = ThresholdText(item: item, units: settings.units)
        let t = config.thresholds
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.dipstick(16, .semibold, relativeTo: .body)).foregroundStyle(Theme.text)
                    Text("Fires after \(Int(config.minDuration)) s out of range")
                        .font(.dipstick(12, relativeTo: .caption)).foregroundStyle(Theme.muted)
                }
                Spacer()
                Toggle(title, isOn: Binding(
                    get: { config.enabled },
                    set: { var c = config; c.enabled = $0; alerts.setConfig(c, for: item) }
                )).labelsHidden().tint(Theme.accent)
            }

            if config.enabled {
                HStack(spacing: 16) {
                    if t.amberLow != nil || t.redLow != nil {
                        bound("Low", amber: fmt.value(t.amberLow), red: fmt.value(t.redLow))
                    }
                    if t.amberHigh != nil || t.redHigh != nil {
                        bound("High", amber: fmt.value(t.amberHigh), red: fmt.value(t.redHigh))
                    }
                }
            }

            HelperLine(item: item)

            Button("Edit thresholds", action: onEdit)
                .buttonStyle(SmallControlButtonStyle())
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .panel()
    }

    private var title: String {
        switch item {
        case .battery: "Battery voltage (engine running)"
        case .longTermTrim: "Long-term fuel trim"
        default: item.name
        }
    }

    private func bound(_ side: String, amber: String, red: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            SmallCapsLabel(side)
            Label(amber, systemImage: "exclamationmark.triangle.fill")
                .font(.readout(13, relativeTo: .body)).foregroundStyle(Theme.amber)
                .accessibilityLabel("\(side) caution at \(amber)")
            Label(red, systemImage: "exclamationmark.octagon.fill")
                .font(.readout(13, relativeTo: .body)).foregroundStyle(Theme.red)
                .accessibilityLabel("\(side) alert at \(red)")
        }
    }
}

/// "Your RSX normally runs X to Y", or how much warm driving the Helper still needs.
struct HelperLine: View {
    @EnvironmentObject private var alerts: AlertCenter
    @EnvironmentObject private var settings: AppSettings
    let item: GaugeItem

    var body: some View {
        let fmt = ThresholdText(item: item, units: settings.units)
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "chart.bar.xaxis").foregroundStyle(Theme.muted)
            if let s = alerts.summary(item) {
                Text("Your RSX normally runs **\(fmt.range(s.low, s.high))**, typically \(fmt.value(s.typical)). From \(Int(s.minutes)) min of warm driving.")
            } else {
                let minutes = Double(alerts.learner.count(item.id)) * alerts.learner.sampleInterval / 60
                Text("Learning your normal range: \(Int(minutes)) of 10 min of warm driving so far.")
            }
        }
        .font(.dipstick(13, relativeTo: .callout))
        .foregroundStyle(Theme.muted)
        .fixedSize(horizontal: false, vertical: true)
    }
}
