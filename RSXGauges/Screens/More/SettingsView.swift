import DipstickDesign
import OBDKit
import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var store: GaugeStore
    @EnvironmentObject private var layouts: LayoutStore
    @State private var importing = false
    @State private var layoutFile: URL?
    @State private var message: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                section("Units") {
                    pickerRow("Temperature", $settings.prefs.units.temperature,
                              [(.fahrenheit, "°F"), (.celsius, "°C")])
                    FormDivider()
                    pickerRow("Speed", $settings.prefs.units.speed,
                              [(.milesPerHour, "mph"), (.kilometersPerHour, "km/h")])
                    FormDivider()
                    pickerRow("Pressure", $settings.prefs.units.pressure,
                              [(.psi, "psi"), (.kilopascal, "kPa")])
                }

                section("Drive screen") {
                    pickerRow("Theme", $settings.prefs.driveTheme, DriveTheme.allCases.map { ($0, $0.title) })
                    FormDivider()
                    toggleRow("Glow", "Subtle backlight bloom (Cluster, dark mode only)", $settings.prefs.glow)
                    FormDivider()
                    sliderRow("Brightness", $settings.prefs.brightness)
                    FormDivider()
                    toggleRow("Auto-dim at night", "8 pm to 6 am", $settings.prefs.autoDim)
                    if settings.prefs.autoDim {
                        FormDivider()
                        sliderRow("Night brightness", $settings.prefs.nightBrightness)
                    }
                    FormDivider()
                    toggleRow("Keep screen awake", "While Drive is showing", $settings.prefs.keepAwake)
                    FormDivider()
                    toggleRow("Turn sideways for Drive", "Works with orientation lock on. Drive is also on the tab bar.", $settings.prefs.rotateToDrive)
                    FormDivider()
                    toggleRow("Gauges on CarPlay and Lock Screen",
                              "Drive's readings as a Live Activity while connected: two dials on the Lock Screen; on the CarPlay Dashboard (iOS 26) those two plus gas and range, or Drive's small gauges before there's a fuel estimate. Long-press it there or in Settings to manage.",
                              $settings.prefs.liveActivity)
                }

                section("Appearance") {
                    pickerRow("Theme", $settings.prefs.appearance, Appearance.allCases.map { ($0, $0.title) })
                }

                section("Adapter") {
                    toggleRow("Demo mode", "Simulated RSX data, clearly labeled DEMO", $settings.prefs.demoMode)
                    FormDivider()
                    NavigationLink { AdapterView() } label: {
                        FormRow(settings.prefs.adapterName ?? "OBDLink CX",
                                subtitle: settings.prefs.adapterID == nil ? "Not paired: tap to pair" : "Paired") {
                            Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.faint)
                        }
                    }
                    .buttonStyle(.plain)
                    FormDivider()
                    NavigationLink { ConnectionReportView() } label: {
                        FormRow("Connection report", subtitle: "Run on the first real connection") {
                            Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.faint)
                        }
                    }
                    .buttonStyle(.plain)
                    FormDivider()
                    carRows
                    if let adapter = store.adapter {
                        FormDivider()
                        FormRow("Adapter", subtitle: adapter.stnDevice ?? adapter.elmVersion) { EmptyView() }
                    }
                    if !store.supported.isEmpty {
                        FormDivider()
                        FormRow("Supported PIDs", subtitle: store.supported.sorted().map { String(format: "%02X", $0) }.joined(separator: " ")) {
                            Text("\(store.supported.count)").font(.readout(15, relativeTo: .body)).foregroundStyle(Theme.text)
                        }
                    }
                }

                section("Live layouts") {
                    FormRow("Export", subtitle: "\(layouts.layouts.count) layouts as JSON") {
                        if let layoutFile {
                            ShareLink(item: layoutFile) { Image(systemName: "square.and.arrow.up") }
                        } else {
                            Button("Prepare") { prepareLayoutExport() }.buttonStyle(SmallControlButtonStyle())
                        }
                    }
                    FormDivider()
                    FormRow("Import", subtitle: "Replaces your layouts") {
                        Button("Choose…") { importing = true }.buttonStyle(SmallControlButtonStyle())
                    }
                }

                if let message {
                    StatusLine(status: .ok, text: message)
                }

                Text("RSX Gauges \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "") · read-only: the only thing it ever sends to the car besides reads is Clear codes, after a confirmation.")
                    .font(.dipstick(12, relativeTo: .caption))
                    .foregroundStyle(Theme.faint)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(16)
        }
        .dipstickScreen()
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
            importLayouts(result)
        }
    }

    // MARK: Rows

    /// Your car vs a guest car. A guest car doesn't teach the Threshold Helper, and its logs are labeled.
    @ViewBuilder private var carRows: some View {
        if store.isSimulated {
            FormRow("Car", subtitle: "Demo data (simulated RSX)") { EmptyView() }
        } else if let car = store.currentCar {
            if store.isGuestCar {
                FormRow("Guest car", subtitle: "\(car.summary). Not your car (\(store.homeCar.summary)), so the Threshold Helper isn't learning from it.") {
                    Button("This is my car") { store.setCurrentCarAsHome() }.buttonStyle(SmallControlButtonStyle())
                }
                if store.guestByHand {
                    FormDivider()
                    toggleRow("Treat as guest car", "Until it disconnects", $store.guestByHand)
                }
            } else {
                FormRow("Your car", subtitle: car.summary) { EmptyView() }
                FormDivider()
                toggleRow("Treat as guest car", "Someone else's car that reads like yours. Until it disconnects.", $store.guestByHand)
            }
        } else {
            FormRow("Your car", subtitle: "\(store.homeCar.summary). Another car is detected automatically and marked GUEST CAR.") { EmptyView() }
        }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle(title)
            VStack(spacing: 0) { content() }.panel()
        }
    }

    private func pickerRow<T: Hashable>(_ label: String, _ binding: Binding<T>, _ options: [(T, String)]) -> some View {
        FormRow(label) {
            Picker(label, selection: binding) {
                ForEach(options, id: \.0) { Text($0.1).tag($0.0) }
            }
            .pickerStyle(.segmented)
            .frame(maxWidth: 190)
        }
    }

    private func toggleRow(_ label: String, _ subtitle: String?, _ binding: Binding<Bool>) -> some View {
        FormRow(label, subtitle: subtitle) {
            Toggle(label, isOn: binding).labelsHidden().tint(Theme.accent)
        }
    }

    private func sliderRow(_ label: String, _ binding: Binding<Double>) -> some View {
        FormRow(label) {
            HStack(spacing: 8) {
                Image(systemName: "sun.min").foregroundStyle(Theme.faint)
                Slider(value: binding, in: 0.15...1).tint(Theme.accent).frame(maxWidth: 160)
                Image(systemName: "sun.max").foregroundStyle(Theme.faint)
            }
        }
    }

    // MARK: Layout export / import

    private func prepareLayoutExport() {
        do {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("rsx-live-layouts.json")
            try layouts.exportData().write(to: url)
            layoutFile = url
        } catch {
            message = "Export failed: \(error.localizedDescription)"
        }
    }

    private func importLayouts(_ result: Result<URL, Error>) {
        do {
            let url = try result.get()
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            try layouts.importData(Data(contentsOf: url))
            message = "Imported \(layouts.layouts.count) layouts."
        } catch {
            message = "Import failed: \(error.localizedDescription)"
        }
    }
}
