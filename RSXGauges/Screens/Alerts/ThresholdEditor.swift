import DipstickDesign
import OBDKit
import SwiftUI

/// Edits one item's amber/red values in display units, with the Helper's suggestion.
struct ThresholdEditor: View {
    @EnvironmentObject private var alerts: AlertCenter
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.dismiss) private var dismiss
    let item: GaugeItem

    @State private var redLow = ""
    @State private var amberLow = ""
    @State private var amberHigh = ""
    @State private var redHigh = ""
    @State private var minDuration = 30.0
    @State private var error: String?

    /// Coolant only alerts high; battery and trim alert both ways.
    private var hasLow: Bool { item != .coolant }
    private var units: UnitPreferences { settings.units }
    private var unitSymbol: String { item.unitSymbol(units) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HelperLine(item: item)
                    if let s = alerts.summary(item) {
                        let suggestion = AlertCenter.suggestion(for: item, from: s)
                        Button("Use suggested values") { load(suggestion) }
                            .buttonStyle(PrimaryButtonStyle())
                        Text("Amber a little outside your normal band, red well outside it.")
                            .font(.dipstick(12, relativeTo: .caption)).foregroundStyle(Theme.faint)
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        SectionTitle("High side")
                        VStack(spacing: 0) {
                            field("Caution at or above", text: $amberHigh, tone: Theme.amber)
                            FormDivider()
                            field("Alert at or above", text: $redHigh, tone: Theme.red)
                        }
                        .panel()
                    }
                    if hasLow {
                        VStack(alignment: .leading, spacing: 8) {
                            SectionTitle("Low side")
                            VStack(spacing: 0) {
                                field("Caution at or below", text: $amberLow, tone: Theme.amber)
                                FormDivider()
                                field("Alert at or below", text: $redLow, tone: Theme.red)
                            }
                            .panel()
                        }
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        SectionTitle("Out of range for")
                        Stepper(value: $minDuration, in: 5...120, step: 5) {
                            Text("\(Int(minDuration)) seconds").font(.readout(15, relativeTo: .body)).foregroundStyle(Theme.text)
                        }
                        .padding(16)
                        .panel()
                    }

                    Text("Leave a field empty to turn that bound off. Values are in \(unitSymbol).")
                        .font(.dipstick(12, relativeTo: .caption)).foregroundStyle(Theme.faint)
                    if let error { StatusLine(status: .alert, text: error) }
                }
                .padding(16)
            }
            .dipstickScreen()
            .navigationTitle(item.label.capitalized)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { save() } }
            }
            .onAppear {
                if let c = alerts.config(item) { load(c.thresholds); minDuration = c.minDuration }
            }
        }
    }

    private func field(_ label: String, text: Binding<String>, tone: Color) -> some View {
        FormRow(label) {
            HStack(spacing: 6) {
                TextField("off", text: text)
                    .keyboardType(.numbersAndPunctuation)
                    .multilineTextAlignment(.trailing)
                    .font(.readout(17, relativeTo: .body))
                    .foregroundStyle(tone)
                    .frame(width: 90)
                Text(unitSymbol).font(.dipstick(13, relativeTo: .body)).foregroundStyle(Theme.muted)
            }
        }
    }

    private func display(_ native: Double?) -> String {
        guard let native else { return "" }
        return item.text(native: native, units)
    }

    private func load(_ t: AlertThresholds) {
        redLow = display(t.redLow)
        amberLow = display(t.amberLow)
        amberHigh = display(t.amberHigh)
        redHigh = display(t.redHigh)
    }

    /// Display text -> native value; nil for empty, throws for junk.
    private func native(_ text: String) throws -> Double? {
        let trimmed = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "+", with: "")
        if trimmed.isEmpty { return nil }
        guard let v = Double(trimmed.replacingOccurrences(of: ",", with: ".")) else { throw EditError.notANumber(text) }
        return UnitConverter.native(v, unit: item.nativeUnit, prefs: units)
    }

    private enum EditError: Error { case notANumber(String) }

    private func save() {
        do {
            let t = AlertThresholds(redLow: hasLow ? try native(redLow) : nil, amberLow: hasLow ? try native(amberLow) : nil,
                                    amberHigh: try native(amberHigh), redHigh: try native(redHigh))
            if let a = t.amberHigh, let r = t.redHigh, r <= a { error = "The high alert must be above the high caution."; return }
            if let a = t.amberLow, let r = t.redLow, r >= a { error = "The low alert must be below the low caution."; return }
            if let lo = t.amberLow ?? t.redLow, let hi = t.amberHigh ?? t.redHigh, lo >= hi {
                error = "The low values must be below the high values."; return
            }
            var c = alerts.config(item) ?? ItemAlertConfig(enabled: true, thresholds: t, minDuration: minDuration)
            c.thresholds = t
            c.minDuration = minDuration
            alerts.setConfig(c, for: item)
            dismiss()
        } catch {
            self.error = "Not a number: \(error)"
        }
    }
}
