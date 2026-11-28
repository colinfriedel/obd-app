import DipstickDesign
import OBDKit
import SwiftUI

/// Finds and pairs the OBDLink CX. It never appears in iOS Settings › Bluetooth,
/// so pairing happens here, within 5 minutes of plugging the adapter in.
struct AdapterView: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var store: GaugeStore
    @StateObject private var scan = ScanModel()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 8) {
                    SectionTitle("Paired adapter")
                    VStack(spacing: 0) {
                        if let name = settings.prefs.adapterName, settings.prefs.adapterID != nil {
                            FormRow(name, subtitle: settings.prefs.demoMode ? "Demo mode is on, so the adapter isn't used" : nil) {
                                Button("Forget") {
                                    settings.prefs.adapterID = nil
                                    settings.prefs.adapterName = nil
                                }
                                .buttonStyle(SmallControlButtonStyle(foreground: Theme.red))
                            }
                            FormDivider()
                        }
                        FormRow("Status") {
                            ConnectionStatusView(state: store.state, isSimulated: store.isSimulated, isGuest: store.isGuestCar)
                                .fixedSize()
                        }
                    }
                    .panel()
                    ConnectionDetail(state: store.state)
                }

                VStack(alignment: .leading, spacing: 8) {
                    SectionTitle("Pair a new adapter")
                    VStack(alignment: .leading, spacing: 10) {
                        step(1, "Plug the OBDLink CX into the diagnostic connector under the dash, by the accelerator pedal. Ignition can be off.")
                        step(2, "Within 5 minutes of plugging it in, tap it below. The adapter only accepts pairing in that window.")
                        step(3, "Accept the iOS pairing request. The CX won't show up in iOS Settings › Bluetooth; that's normal.")
                    }
                    .padding(16)
                    .panel()
                }

                VStack(alignment: .leading, spacing: 8) {
                    SectionTitle("Nearby") {
                        if scan.scanning && scan.bluetooth.message == nil { ProgressView().controlSize(.small) }
                    }
                    if let message = scan.bluetooth.message {
                        StatusLine(status: .alert, text: message, icon: "antenna.radiowaves.left.and.right.slash")
                    } else if scan.adapters.isEmpty {
                        Text("Looking for adapters…")
                            .font(.dipstick(14, relativeTo: .body)).foregroundStyle(Theme.muted)
                            .padding(16).frame(maxWidth: .infinity, alignment: .leading).panel()
                    } else {
                        PanelList(scan.adapters) { adapter in
                            Button { pair(adapter) } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: adapter.looksLikeOBD ? "car.side" : "dot.radiowaves.left.and.right")
                                        .foregroundStyle(adapter.looksLikeOBD ? Theme.accent : Theme.faint)
                                        .frame(width: 24)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(adapter.name).font(.dipstick(15, .semibold, relativeTo: .body)).foregroundStyle(Theme.text)
                                        Text(adapter.looksLikeOBD ? "OBD adapter" : "Other Bluetooth device")
                                            .font(.dipstick(11, relativeTo: .caption)).foregroundStyle(Theme.faint)
                                    }
                                    Spacer()
                                    SignalBars(rssi: adapter.rssi)
                                    if adapter.id == settings.prefs.adapterID {
                                        Image(systemName: "checkmark").foregroundStyle(Theme.accent)
                                    }
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityHint("Pairs this adapter and connects")
                        }
                    }
                }
            }
            .padding(16)
        }
        .dipstickScreen()
        .navigationTitle("Adapter")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { scan.start() }
        .onDisappear { scan.stop() }
    }

    private func pair(_ adapter: DiscoveredAdapter) {
        settings.prefs.adapterID = adapter.id
        settings.prefs.adapterName = adapter.name
        settings.prefs.demoMode = false
    }

    private func step(_ n: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("\(n)").font(.readout(14, relativeTo: .body)).foregroundStyle(Theme.accent).frame(width: 16)
            Text(text).font(.dipstick(14, relativeTo: .body)).foregroundStyle(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Wraps the OBDKit scanner for SwiftUI.
@MainActor
private final class ScanModel: ObservableObject {
    @Published var adapters: [DiscoveredAdapter] = []
    @Published var bluetooth: BluetoothState = .unknown
    @Published var scanning = false
    private var scanner: BLEAdapterScanner?

    func start() {
        let scanner = scanner ?? BLEAdapterScanner()
        self.scanner = scanner
        scanner.onUpdate = { [weak self] in self?.adapters = $0 }
        scanner.onStateChange = { [weak self] in self?.bluetooth = $0 }
        scanner.start()
        scanning = true
    }

    func stop() {
        scanner?.stop()
        scanning = false
    }
}

/// Signal strength as four bars plus an accessible label.
private struct SignalBars: View {
    let rssi: Int

    private var bars: Int {
        switch rssi {
        case (-60)...: 4
        case (-70)...: 3
        case (-80)...: 2
        default: 1
        }
    }

    var body: some View {
        HStack(alignment: .bottom, spacing: 2) {
            ForEach(1...4, id: \.self) { i in
                RoundedRectangle(cornerRadius: 1)
                    .fill(i <= bars ? Theme.text : Theme.divider)
                    .frame(width: 3, height: CGFloat(3 + i * 3))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Signal \(bars) of 4")
    }
}

/// Runs the first-connection checks and shows/shares the result with the raw log.
struct ConnectionReportView: View {
    @EnvironmentObject private var store: GaugeStore
    @EnvironmentObject private var settings: AppSettings
    @State private var report: ConnectionReport?
    @State private var running = false
    @State private var errorText: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Checks what your car actually answers: protocol, which live readings are supported, battery voltage from the adapter, the O2 sensor type, and how fast the K-line is. Run it once on the first real connection, engine idling and warm, then share it with the raw log.")
                    .font(.dipstick(13, relativeTo: .body))
                    .foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)

                ConnectionStatusView(state: store.state, isSimulated: store.isSimulated, isGuest: store.isGuestCar)

                Button { Task { await run() } } label: {
                    if running {
                        HStack(spacing: 12) { ProgressView(); Text("Checking…") }
                    } else {
                        Label(report == nil ? "Run connection report" : "Run again", systemImage: "stethoscope")
                    }
                }
                .buttonStyle(BigActionButtonStyle())
                .disabled(!store.isLive || running)

                if let errorText { StatusLine(status: .alert, text: errorText) }
                if let report { results(report) }
            }
            .padding(16)
        }
        .dipstickScreen()
        .navigationTitle("Connection report")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func run() async {
        running = true
        errorText = nil
        defer { running = false }
        do { report = try await store.runConnectionReport() } catch { errorText = "Report failed: \(error)" }
    }

    @ViewBuilder
    private func results(_ r: ConnectionReport) -> some View {
        if r.isSimulated {
            StatusLine(status: .caution, text: "Demo mode: this report is from the simulator, not your car.")
        }
        VStack(spacing: 0) {
            FormRow("Adapter") { value(r.adapter?.stnDevice ?? r.adapter?.elmVersion ?? "unknown") }
            FormDivider()
            FormRow("Protocol", subtitle: r.protocolDescription) { value(r.protocolNumber ?? "?") }
            FormDivider()
            FormRow("Battery (ATRV)", subtitle: r.batteryVoltage == nil ? "No answer: battery voltage would need PID 42 instead" : "From the adapter, costs no K-line time") {
                value(r.batteryVoltage.map { String(format: "%.2f V", $0) } ?? "—")
            }
            FormDivider()
            FormRow("K-line speed", subtitle: r.averageLatencyMs.map { String(format: "%.0f ms per request", $0) }) {
                value(r.requestsPerSecond.map { String(format: "%.1f req/s", $0) } ?? "—")
            }
            if let vin = r.vin {
                FormDivider()
                FormRow("VIN") { value(vin) }
            }
        }
        .panel()

        VStack(alignment: .leading, spacing: 8) {
            SectionTitle("O2 sensor")
            Text(r.o2Format.description + (r.o2SensorsPresent.map { "\nSensors: \($0)" } ?? ""))
                .font(.dipstick(14, relativeTo: .body)).foregroundStyle(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
                .padding(16).frame(maxWidth: .infinity, alignment: .leading).panel()
        }

        VStack(alignment: .leading, spacing: 8) {
            SectionTitle("Supported (\(r.supportedPIDs.count))")
            VStack(spacing: 0) {
                ForEach(Array(r.samples.enumerated()), id: \.offset) { index, sample in
                    if index > 0 { FormDivider() }
                    FormRow(PIDRegistry.definition(for: sample.pid)?.name ?? String(format: "PID %02X", sample.pid),
                            subtitle: sample.raw.map { String(format: "%02X", $0) }.joined(separator: " ")) {
                        value(sampleText(sample))
                    }
                }
            }
            .panel()
            if !r.undecodedPIDs.isEmpty {
                Text("Also answered, no live decoder: " + r.undecodedPIDs.map { String(format: "%02X", $0) }.joined(separator: " "))
                    .font(.dipstick(12, relativeTo: .caption)).foregroundStyle(Theme.faint)
            }
        }

        ShareLink(item: r.textSummary(), subject: Text("RSX connection report")) {
            Label("Share report", systemImage: "square.and.arrow.up")
        }
        .buttonStyle(PrimaryButtonStyle())
        if let log = store.rawLogURL {
            ShareLink(item: log) { Label("Share raw log", systemImage: "doc.text") }
                .buttonStyle(BigActionButtonStyle())
        }
    }

    private func value(_ text: String) -> some View {
        Text(text).font(.readout(15, relativeTo: .body)).foregroundStyle(Theme.text).multilineTextAlignment(.trailing)
    }

    private func sampleText(_ reading: Reading) -> String {
        let item = GaugeItem.pid(reading.pid)
        switch reading.value {
        case .fuelSystem(let s): return s.system1.shortDescription
        case .text(let t): return t
        case .wideRangeOxygen(let lambda, _), .wideRangeOxygenCurrent(let lambda, _): return String(format: "λ %.3f", lambda)
        default:
            guard let n = reading.value.primary else { return "—" }
            return item.text(native: n, settings.units) + " " + item.unitSymbol(settings.units)
        }
    }
}
