import AppIntents

/// "Start RSX Gauges" for Shortcuts, meant for a "When CarPlay connects" automation: connects
/// to the adapter and puts up the Live Activity (CarPlay Dashboard, Lock Screen) without
/// opening the app. Being a Live Activity intent is what lets it start one from the background.
@available(iOS 17.0, *)
struct StartGaugesIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Start RSX Gauges"
    static let description = IntentDescription(
        "Connects to your OBD adapter and shows your gauges on the CarPlay Dashboard and Lock Screen, without opening the app."
    )
    static let openAppWhenRun = false

    /// Shortcuts gives an action about 30 s; the K-line wake-up takes up to about 10 s.
    private static let waitForCar: Duration = .seconds(20)

    @MainActor
    func perform() async throws -> some IntentResult {
        let app = AppServices.shared
        app.startIfNeeded()
        app.liveActivity.startNow()
        // Stay awake through the connection so iOS doesn't suspend the app halfway; after
        // that, Bluetooth traffic keeps it running.
        let deadline = ContinuousClock.now + Self.waitForCar
        while !app.store.isLive, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(500))
        }
        return .result()
    }
}
