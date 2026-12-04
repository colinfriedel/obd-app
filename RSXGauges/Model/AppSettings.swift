import Combine
import Foundation
import OBDKit
import SwiftUI

enum DriveTheme: String, Codable, CaseIterable, Identifiable {
    case dipstick, cluster
    var id: String { rawValue }
    var title: String { self == .dipstick ? "Dipstick" : "Cluster" }
}

enum Appearance: String, Codable, CaseIterable, Identifiable {
    case dark, light, system
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    var colorScheme: ColorScheme? {
        switch self {
        case .dark: .dark
        case .light: .light
        case .system: nil
        }
    }
}

/// What the Drive screen's slots show. Defaults follow the spec: the cluster already
/// shows rpm and speed, so the app's big dials show exact coolant and battery voltage.
struct DriveSlots: Codable, Equatable {
    var bigLeft: GaugeItem = .coolant
    var bigRight: GaugeItem = .battery
    var smallLeft: GaugeItem = .intakeAir
    var smallRight: GaugeItem = .longTermTrim

    var all: [GaugeItem] { [bigLeft, bigRight, smallLeft, smallRight] }
}

struct Preferences: Equatable {
    var units = UnitPreferences.us
    /// Drive screen theme. The rest of the app stays Dipstick-styled.
    var driveTheme: DriveTheme = .cluster
    var appearance: Appearance = .dark
    var glow = true
    /// Drive screen brightness, 0.15-1.
    var brightness = 1.0
    /// Dim the Drive screen at night (8 pm - 6 am) to `nightBrightness`.
    var autoDim = false
    var nightBrightness = 0.45
    var keepAwake = true
    /// Hold the phone sideways to show Drive, upright for the other screens.
    var rotateToDrive = true
    var demoMode = true
    /// The paired OBDLink CX (CoreBluetooth peripheral identifier; specific to this phone).
    var adapterID: UUID?
    var adapterName: String?
    /// The Throttle tile shows engine load instead (tap toggles).
    var throttleShowsLoad = false
    /// Drive's mpg readout shows the trip average instead of live (tap toggles).
    var economyShowsTrip = false
    var drive = DriveSlots()
    /// Drive's two big dials as a Live Activity: CarPlay Dashboard (iOS 26), Lock Screen, Dynamic Island.
    var liveActivity = true
}

// Decodes field by field so preferences saved by an older build (missing newer keys) still load.
extension Preferences: Codable {
    private enum CodingKeys: String, CodingKey {
        case units, driveTheme, appearance, glow, brightness, autoDim, nightBrightness, keepAwake
        case rotateToDrive, demoMode, adapterID, adapterName, throttleShowsLoad, economyShowsTrip, drive, liveActivity
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = Preferences()
        units = try c.decodeIfPresent(UnitPreferences.self, forKey: .units) ?? d.units
        driveTheme = try c.decodeIfPresent(DriveTheme.self, forKey: .driveTheme) ?? d.driveTheme
        appearance = try c.decodeIfPresent(Appearance.self, forKey: .appearance) ?? d.appearance
        glow = try c.decodeIfPresent(Bool.self, forKey: .glow) ?? d.glow
        brightness = try c.decodeIfPresent(Double.self, forKey: .brightness) ?? d.brightness
        autoDim = try c.decodeIfPresent(Bool.self, forKey: .autoDim) ?? d.autoDim
        nightBrightness = try c.decodeIfPresent(Double.self, forKey: .nightBrightness) ?? d.nightBrightness
        keepAwake = try c.decodeIfPresent(Bool.self, forKey: .keepAwake) ?? d.keepAwake
        rotateToDrive = try c.decodeIfPresent(Bool.self, forKey: .rotateToDrive) ?? d.rotateToDrive
        demoMode = try c.decodeIfPresent(Bool.self, forKey: .demoMode) ?? d.demoMode
        adapterID = try c.decodeIfPresent(UUID.self, forKey: .adapterID)
        adapterName = try c.decodeIfPresent(String.self, forKey: .adapterName)
        throttleShowsLoad = try c.decodeIfPresent(Bool.self, forKey: .throttleShowsLoad) ?? d.throttleShowsLoad
        economyShowsTrip = try c.decodeIfPresent(Bool.self, forKey: .economyShowsTrip) ?? d.economyShowsTrip
        drive = try c.decodeIfPresent(DriveSlots.self, forKey: .drive) ?? d.drive
        liveActivity = try c.decodeIfPresent(Bool.self, forKey: .liveActivity) ?? d.liveActivity
    }
}

/// User preferences, saved to UserDefaults as JSON.
final class AppSettings: ObservableObject {
    @Published var prefs: Preferences {
        didSet { save() }
    }

    private let defaults: UserDefaults
    private static let key = "preferences.v1"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.key),
           let saved = try? JSONDecoder().decode(Preferences.self, from: data) {
            prefs = saved
        } else {
            prefs = Preferences()
        }
    }

    var units: UnitPreferences { prefs.units }

    /// Brightness to use right now, honoring auto-dim.
    func effectiveBrightness(at date: Date = Date()) -> Double {
        let hour = Calendar.current.component(.hour, from: date)
        let night = hour >= 20 || hour < 6
        return prefs.autoDim && night ? min(prefs.brightness, prefs.nightBrightness) : prefs.brightness
    }

    private func save() {
        if let data = try? JSONEncoder().encode(prefs) { defaults.set(data, forKey: Self.key) }
    }
}
