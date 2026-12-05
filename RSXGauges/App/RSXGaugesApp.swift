import DipstickDesign
import SwiftUI

@main
struct RSXGaugesApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var settings: AppSettings
    @StateObject private var store: GaugeStore
    @StateObject private var alerts: AlertCenter
    @StateObject private var fuel: FuelTracker
    @StateObject private var liveActivity: LiveActivityController
    @StateObject private var layouts = LayoutStore()
    @StateObject private var notes = CodeNotes()

    init() {
        DipstickFonts.register()
        let app = AppServices.shared
        _settings = StateObject(wrappedValue: app.settings)
        _store = StateObject(wrappedValue: app.store)
        _alerts = StateObject(wrappedValue: app.alerts)
        _fuel = StateObject(wrappedValue: app.fuel)
        _liveActivity = StateObject(wrappedValue: app.liveActivity)
    }

    private func restart() { AppServices.shared.restart() }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(settings)
                .environmentObject(store)
                .environmentObject(alerts)
                .environmentObject(fuel)
                .environmentObject(layouts)
                .environmentObject(notes)
                .preferredColorScheme(settings.prefs.appearance.colorScheme)
                .tint(Theme.accent)
                .task { AppServices.shared.startIfNeeded() }
                .onChange(of: settings.prefs.demoMode) { _ in restart() }
                .onChange(of: settings.prefs.adapterID) { _ in restart() }
        }
    }
}

enum AppTab: Hashable {
    case drive, live, codes, alerts, more
}

/// Hold the phone sideways for Drive (full screen, gauges only), upright for everything else.
/// Drive sits on top of the tab view so the tabs keep their place underneath.
struct RootView: View {
    @EnvironmentObject private var settings: AppSettings
    @StateObject private var holdDetector = HoldDetector()
    @State private var tab: AppTab = .live
    @State private var showingDrive = false

    var body: some View {
        ZStack {
            TabView(selection: tabSelection) {
                // The Drive tab is a shortcut for when the phone is lying flat: it opens Drive
                // instead of switching tabs.
                Color.clear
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
            .onAppear { if !showingDrive { Orientation.portrait() } }

            if showingDrive {
                DriveView(onExit: { showingDrive = false })
                    .transition(.opacity)
                    .zIndex(1)
            }
        }
        .overlay(alignment: .top) { AlertBannerStack(compact: showingDrive) }
        .animation(.easeInOut(duration: 0.2), value: showingDrive)
        .onAppear { updateDetector() }
        .onChange(of: settings.prefs.rotateToDrive) { _ in updateDetector() }
        // Edge-triggered: only a change in how the phone is held switches screens, so tapping
        // Drive while holding the phone upright (or Exit while sideways) sticks.
        .onChange(of: holdDetector.hold) { hold in
            guard settings.prefs.rotateToDrive, let hold else { return }
            showingDrive = hold == .landscape
        }
        .onChange(of: showingDrive) { showing in
            if !showing { Orientation.portrait() }
        }
        // The range widget's tap.
        .onOpenURL { url in
            if url.scheme == RangeSnapshot.driveURL.scheme, url.host == RangeSnapshot.driveURL.host { showingDrive = true }
        }
    }

    private var tabSelection: Binding<AppTab> {
        Binding(
            get: { tab },
            set: { newTab in
                if newTab == .drive { showingDrive = true } else { tab = newTab }
            }
        )
    }

    private func updateDetector() {
        if settings.prefs.rotateToDrive { holdDetector.start() } else { holdDetector.stop() }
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
