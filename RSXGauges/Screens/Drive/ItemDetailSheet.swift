import DipstickDesign
import OBDKit
import SwiftUI

/// Tap a gauge or tile: trip min/max/average and the last 60 seconds.
struct ItemDetailSheet: View {
    let item: GaugeItem
    @EnvironmentObject private var store: GaugeStore
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let value = ItemValue(item, store: store, prefs: settings.units)
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text(item.name.uppercased())
                        .font(.dipstick(15, .semibold, relativeTo: .headline))
                        .tracking(2)
                        .foregroundStyle(Theme.text)
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button("Done") { dismiss() }.buttonStyle(SmallControlButtonStyle())
                }

                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    MonoNumber(text: value.text ?? "--", size: 48,
                               color: value.text == nil || value.isStale ? Theme.faint : Theme.text)
                    Text(value.unit).font(.dipstick(14, relativeTo: .body)).foregroundStyle(Theme.muted)
                    Spacer()
                    if value.isStale { SmallCapsLabel("Stale", color: Theme.faint) }
                    if let rate = value.rateText { SmallCapsLabel(rate, color: Theme.faint) }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(value.accessibilityText)

                VStack(alignment: .leading, spacing: 8) {
                    SectionTitle("Last 60 seconds")
                    chart(value)
                }

                VStack(alignment: .leading, spacing: 8) {
                    SectionTitle("This trip") {
                        Button("Reset") { store.resetTrip() }
                            .font(.dipstick(12, .semibold, relativeTo: .caption))
                            .foregroundStyle(Theme.accentText)
                    }
                    TileRow {
                        stat("Min", value.trip.map { value.text(native: $0.min) })
                        stat("Average", value.trip.map { value.text(native: $0.average) })
                        stat("Max", value.trip.map { value.text(native: $0.max) })
                    }
                    Text("Since \(store.tripStarted.formatted(date: .omitted, time: .shortened))")
                        .font(.dipstick(12, relativeTo: .caption))
                        .foregroundStyle(Theme.faint)
                }

                VStack(alignment: .leading, spacing: 8) {
                    SectionTitle("What it means")
                    Text(item.explanation)
                        .font(.dipstick(14, relativeTo: .body))
                        .foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(20)
        }
        .background(Theme.ground.ignoresSafeArea())
    }

    private func chart(_ value: ItemValue) -> some View {
        let values = value.points.map(\.value)
        let lo = values.min(), hi = values.max()
        return HStack(alignment: .top, spacing: 8) {
            Sparkline(points: value.points, now: store.now, lineWidth: 2)
                .frame(height: 110)
            VStack(alignment: .trailing) {
                Text(hi.map { value.item.format($0, value.prefs) } ?? "")
                Spacer()
                Text(lo.map { value.item.format($0, value.prefs) } ?? "")
            }
            .font(.readout(11, relativeTo: .caption2))
            .foregroundStyle(Theme.faint)
            .frame(height: 110)
        }
        .padding(12)
        .panel(radius: Theme.Radius.tile)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(values.isEmpty ? "No data in the last minute"
            : "Last minute ranged from \(value.item.format(lo!, value.prefs)) to \(value.item.format(hi!, value.prefs)) \(value.unit)")
    }

    private func stat(_ label: String, _ text: String?) -> some View {
        ReadoutTile(label, height: 72) {
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                MonoNumber(text: text ?? "--", size: 22, color: text == nil ? Theme.faint : Theme.text)
                Text(ItemValue(item, store: store, prefs: settings.units).unit)
                    .font(.dipstick(10, relativeTo: .caption2))
                    .foregroundStyle(Theme.muted)
            }
        }
    }
}

/// Edit the Drive screen: theme and which item goes in each slot.
struct DriveEditSheet: View {
    @EnvironmentObject private var store: GaugeStore
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.dismiss) private var dismiss

    private var candidates: [GaugeItem] {
        GaugeItem.available(supported: store.supported).filter(\.isNumeric)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 8) {
                        SectionTitle("Theme")
                        Picker("Theme", selection: $settings.prefs.driveTheme) {
                            ForEach(DriveTheme.allCases) { Text($0.title).tag($0) }
                        }
                        .pickerStyle(.segmented)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        SectionTitle("Big gauges")
                        VStack(spacing: 0) {
                            slotRow("Left", $settings.prefs.drive.bigLeft)
                            FormDivider()
                            slotRow("Right", $settings.prefs.drive.bigRight)
                        }
                        .panel()
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        SectionTitle("Small gauges (Cluster)")
                        VStack(spacing: 0) {
                            slotRow("Left", $settings.prefs.drive.smallLeft)
                            FormDivider()
                            slotRow("Right", $settings.prefs.drive.smallRight)
                        }
                        .panel()
                    }
                    Text("The car's own cluster already shows rpm and speed, so the defaults are exact coolant temperature and battery voltage. Each extra item shares the K-line's ~7 requests per second.")
                        .font(.dipstick(12, relativeTo: .caption))
                        .foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Restore defaults") { settings.prefs.drive = DriveSlots() }
                        .buttonStyle(SmallControlButtonStyle())
                }
                .padding(16)
            }
            .background(Theme.ground.ignoresSafeArea())
            .navigationTitle("Drive layout")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }

    private func slotRow(_ label: String, _ binding: Binding<GaugeItem>) -> some View {
        FormRow(label) {
            Picker(label, selection: binding) {
                ForEach(candidates) { Text($0.name).tag($0) }
            }
            .pickerStyle(.menu)
            .tint(Theme.text)
        }
    }
}
