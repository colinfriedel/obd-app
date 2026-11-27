import DipstickDesign
import OBDKit
import SwiftUI
import UniformTypeIdentifiers

/// Alerts arrive in phase 5. Until then this screen says what's always on and what's coming.
struct AlertsView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                ScreenHeader("Alerts")
                VStack(alignment: .leading, spacing: 8) {
                    SectionTitle("Always on")
                    VStack(spacing: 0) {
                        FormRow("Data stale") { StatusLine(status: .ok, text: "On") }
                        FormDivider()
                        FormRow("Adapter disconnected") { StatusLine(status: .ok, text: "On") }
                    }
                    .panel()
                    Text("Shown in the status strip on every screen today; banners, haptics and sounds come with the alerts build.")
                        .font(.dipstick(12, relativeTo: .caption)).foregroundStyle(Theme.faint)
                }
                VStack(alignment: .leading, spacing: 8) {
                    SectionTitle("Coming next")
                    Text("Per-item high/low thresholds, the Threshold Helper (learns your RSX's normal range over the first few drives and suggests amber and red values), and the alert history.")
                        .font(.dipstick(14, relativeTo: .body))
                        .foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .panel()
                }
            }
            .padding(16)
        }
        .dipstickScreen()
    }
}

private struct MoreLink: Identifiable {
    let id: String
    let icon: String
    let subtitle: String
}

struct MoreView: View {
    private let links = [
        MoreLink(id: "Adapter", icon: "dot.radiowaves.left.and.right", subtitle: "Pair the OBDLink CX"),
        MoreLink(id: "Connection report", icon: "stethoscope", subtitle: "What your car supports; run on first connection"),
        MoreLink(id: "Settings", icon: "gearshape", subtitle: "Units, Drive screen, demo mode"),
        MoreLink(id: "Log export", icon: "doc.text", subtitle: "Raw adapter log and readings CSV"),
        MoreLink(id: "Reference", icon: "book", subtitle: "Blink codes, connector location, glossary"),
        MoreLink(id: "Dipstick", icon: "arrow.up.right.square", subtitle: "Export codes and trips to Dipstick"),
    ]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    ScreenHeader("More")
                    PanelList(links) { link in
                        NavigationLink(value: link.id) {
                            HStack(spacing: 14) {
                                Image(systemName: link.icon)
                                    .font(.system(size: 18))
                                    .foregroundStyle(Theme.muted)
                                    .frame(width: 26)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(link.id).font(.dipstick(16, .semibold, relativeTo: .body)).foregroundStyle(Theme.text)
                                    Text(link.subtitle).font(.dipstick(12, relativeTo: .caption)).foregroundStyle(Theme.muted)
                                }
                                Spacer()
                                Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.faint)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(16)
            }
            .dipstickScreen()
            .navigationDestination(for: String.self) { id in
                switch id {
                case "Settings": SettingsView()
                case "Adapter": AdapterView()
                case "Connection report": ConnectionReportView()
                case "Log export": LogExportView()
                case "Reference": PlaceholderView(title: "Reference", text: "The SRS and ABS blink-code procedure (SCS connector), where the diagnostic connector is, and a glossary of every live reading arrive with the alerts build. The glossary text already shows in each gauge's detail sheet.")
                default: PlaceholderView(title: "Dipstick", text: "v1 is export-only: \"Log this to Dipstick\" on each trouble code already shares a text summary. Trip summaries and an App Group link come later.")
                }
            }
        }
    }
}

private struct PlaceholderView: View {
    let title: String
    let text: String

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(text)
                    .font(.dipstick(14, relativeTo: .body))
                    .foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .panel()
            }
            .padding(16)
        }
        .dipstickScreen()
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Raw adapter log (every command and response) and a CSV of decoded readings.
struct LogExportView: View {
    @EnvironmentObject private var store: GaugeStore
    @EnvironmentObject private var settings: AppSettings
    @State private var csvURL: URL?
    @State private var errorText: String?

    private var logFiles: [URL] {
        let files = (try? FileManager.default.contentsOfDirectory(at: store.logDirectory, includingPropertiesForKeys: [.creationDateKey])) ?? []
        return files.filter { $0.pathExtension == "log" }.sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 8) {
                    SectionTitle("Readings")
                    VStack(alignment: .leading, spacing: 10) {
                        Text("\(store.readingsCount) readings this session, in your display units, with the raw bytes.")
                            .font(.dipstick(13, relativeTo: .body)).foregroundStyle(Theme.muted)
                        if let csvURL {
                            ShareLink(item: csvURL) { Label("Share CSV", systemImage: "square.and.arrow.up") }
                                .buttonStyle(PrimaryButtonStyle())
                        } else {
                            Button("Prepare CSV") {
                                do { csvURL = try store.exportCSV(units: settings.units) } catch { errorText = "\(error)" }
                            }
                            .buttonStyle(PrimaryButtonStyle())
                            .disabled(store.readingsCount == 0)
                        }
                    }
                    .padding(16)
                    .panel()
                }
                VStack(alignment: .leading, spacing: 8) {
                    SectionTitle("Raw adapter logs")
                    Text("Every command and response, one file per session. Send the first real-car log along when checking decoders. Files are also in the Files app under RSX Gauges › Logs.")
                        .font(.dipstick(12, relativeTo: .caption)).foregroundStyle(Theme.faint)
                        .fixedSize(horizontal: false, vertical: true)
                    if logFiles.isEmpty {
                        Text("No logs yet.").font(.dipstick(14, relativeTo: .body)).foregroundStyle(Theme.muted)
                    } else {
                        VStack(spacing: 0) {
                            ForEach(Array(logFiles.prefix(20).enumerated()), id: \.element) { index, url in
                                if index > 0 { FormDivider() }
                                FormRow(url.deletingPathExtension().lastPathComponent.replacingOccurrences(of: "obd-", with: ""),
                                        subtitle: url == store.rawLogURL ? "Current session" : nil) {
                                    ShareLink(item: url) { Image(systemName: "square.and.arrow.up") }
                                        .accessibilityLabel("Share log")
                                }
                            }
                        }
                        .panel()
                    }
                }
                if let errorText { StatusLine(status: .alert, text: errorText) }
            }
            .padding(16)
        }
        .dipstickScreen()
        .navigationTitle("Log export")
        .navigationBarTitleDisplayMode(.inline)
        .task { await store.flushLog() }
    }
}
