import DipstickDesign
import SwiftUI

@main
struct RSXGaugesApp: App {
    @StateObject private var settings = AppSettings()
    @StateObject private var store = GaugeStore()
    @StateObject private var layouts = LayoutStore()
    @StateObject private var notes = CodeNotes()

    init() {
        DipstickFonts.register()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(settings)
                .environmentObject(store)
                .environmentObject(layouts)
                .environmentObject(notes)
                .preferredColorScheme(settings.prefs.appearance.colorScheme)
                .tint(Theme.accent)
                .task { store.start(demo: settings.prefs.demoMode) }
                .onChange(of: settings.prefs.demoMode) { demo in store.start(demo: demo) }
        }
    }
}

enum AppTab: Hashable {
    case drive, live, codes, alerts, more
}

struct RootView: View {
    @State private var tab: AppTab = .drive

    var body: some View {
        TabView(selection: $tab) {
            DriveView()
                .tabItem { Label("Drive", systemImage: "gauge.with.dots.needle.67percent") }
                .tag(AppTab.drive)
            LiveView()
                .tabItem { Label("Live", systemImage: "square.grid.2x2") }
                .tag(AppTab.live)
            CodesView()
                .tabItem { Label("Codes", systemImage: "engine.combustion") }
                .tag(AppTab.codes)
            AlertsView()
                .tabItem { Label("Alerts", systemImage: "exclamationmark.triangle") }
                .tag(AppTab.alerts)
            MoreView()
                .tabItem { Label("More", systemImage: "ellipsis.circle") }
                .tag(AppTab.more)
        }
    }
}

extension View {
    /// Dipstick ground behind a tab, with a solid tab bar.
    func dipstickScreen() -> some View {
        background(Theme.ground.ignoresSafeArea())
            .toolbarBackground(Theme.ground, for: .tabBar)
            .toolbarBackground(.visible, for: .tabBar)
    }
}
