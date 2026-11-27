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

struct Preferences: Codable, Equatable {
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
    var demoMode = true
    /// The Throttle tile shows engine load instead (tap toggles).
    var throttleShowsLoad = false
    var drive = DriveSlots()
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
