import Foundation

/// The app's long-lived models, shared by the UI and by Shortcuts actions that run with the
/// app in the background (where no window, and so no SwiftUI view, ever appears).
@MainActor
final class AppServices {
    static let shared = AppServices()

    let settings: AppSettings
    let store: GaugeStore
    let alerts: AlertCenter
    let fuel: FuelTracker
    let liveActivity: LiveActivityController
    let rangeWidget: RangeWidgetController

    private init() {
        settings = AppSettings()
        store = GaugeStore()
        alerts = AlertCenter(store: store, settings: settings)
        fuel = FuelTracker(store: store)
        liveActivity = LiveActivityController(store: store, alerts: alerts, settings: settings, fuel: fuel)
        rangeWidget = RangeWidgetController(fuel: fuel, settings: settings)
    }

    /// Starts a session with the current settings (the adapter, or Demo), replacing any running one.
    func restart() {
        store.start(demo: settings.prefs.demoMode, adapterID: settings.prefs.adapterID,
                    adapterName: settings.prefs.adapterName)
    }

    /// Starts a session unless one is already running, so opening the app mid-drive (after the
    /// Shortcuts action started it) doesn't drop the connection.
    func startIfNeeded() {
        if !store.isRunning { restart() }
    }
}
