import DipstickDesign
import OBDKit
import SwiftUI

/// Static, offline reference (spec 3.5): the diagnostic connector, reading SRS and ABS
/// codes by blink count, and a glossary of every live reading.
struct ReferenceView: View {
    @EnvironmentObject private var store: GaugeStore
    @State private var showAllReadings = false

    private var glossaryItems: [GaugeItem] {
        let pids = PIDRegistry.all
            .filter { showAllReadings || store.supported.isEmpty || store.supported.contains($0.code) }
            .map { GaugeItem.pid($0.code) }
        return [.battery] + pids
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                section("Diagnostic connector") {
                    paragraph("The 16-pin OBD-II connector is under the dash on the driver's side, by the accelerator pedal. The OBDLink CX plugs in there. It only reads the engine computer: SRS (airbag) and ABS codes need the blink method below.")
                }

                section("SRS and ABS codes by blink count") {
                    VStack(alignment: .leading, spacing: 12) {
                        warning("Read the service manual first: SRS on pages 23-20 and 23-21, ABS on pages 19-33 and 19-34. They show the service check (SCS) connector's location, which pins to bridge, and the code tables. This is a reminder of the steps, not a replacement.")
                        warning("Never probe or unplug the yellow SRS connectors or harness. Airbag circuits can fire if handled wrongly.")
                        steps([
                            "Ignition off.",
                            "Bridge the two pins of the 2-pin service check (SCS) connector with the Honda SCS service connector (or as the manual shows).",
                            "Turn the ignition ON (engine off). Don't press the brake pedal.",
                            "Watch the SRS or ABS light. After it comes on, it blinks the stored code: count the long and short blinks and look the number up in the manual's table.",
                            "Ignition off, then remove the SCS connector. Leaving it bridged can affect other systems.",
                        ])
                        paragraph("If the light stays on solid or never blinks a code, the manual's troubleshooting pages for that system come next.")
                    }
                }

                section("Live readings") {
                    VStack(alignment: .leading, spacing: 10) {
                        Toggle("Include readings your car doesn't report", isOn: $showAllReadings)
                            .font(.dipstick(13, relativeTo: .callout))
                            .foregroundStyle(Theme.muted)
                            .tint(Theme.accent)
                        VStack(spacing: 0) {
                            ForEach(Array(glossaryItems.enumerated()), id: \.element) { index, item in
                                if index > 0 { FormDivider() }
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(alignment: .firstTextBaseline) {
                                        Text(item.name).font(.dipstick(15, .semibold, relativeTo: .body)).foregroundStyle(Theme.text)
                                        Spacer()
                                        Text(item.label).font(.readout(11, relativeTo: .caption2)).foregroundStyle(Theme.faint)
                                    }
                                    Text(item.explanation)
                                        .font(.dipstick(13, relativeTo: .callout))
                                        .foregroundStyle(Theme.muted)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                .padding(.horizontal, 16)
                                .padding(.vertical, 12)
                                .accessibilityElement(children: .combine)
                            }
                        }
                        .panel()
                    }
                }
            }
            .padding(16)
        }
        .dipstickScreen()
        .navigationTitle("Reference")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle(title)
            content()
        }
    }

    private func paragraph(_ text: String) -> some View {
        Text(text)
            .font(.dipstick(14, relativeTo: .body))
            .foregroundStyle(Theme.muted)
            .fixedSize(horizontal: false, vertical: true)
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .panel()
    }

    private func warning(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.amber)
            Text(text)
                .font(.dipstick(13, relativeTo: .callout))
                .foregroundStyle(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.tile).fill(Theme.amberPillFill))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Warning: \(text)")
    }

    private func steps(_ items: [String]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(items.enumerated()), id: \.offset) { i, text in
                HStack(alignment: .top, spacing: 10) {
                    Text("\(i + 1)").font(.readout(14, relativeTo: .body)).foregroundStyle(Theme.accentText).frame(width: 18)
                    Text(text).font(.dipstick(14, relativeTo: .body)).foregroundStyle(Theme.text)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .panel()
    }
}
