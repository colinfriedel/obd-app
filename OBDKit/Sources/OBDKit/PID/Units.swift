import Foundation

/// The unit a decoder produces (always the SAE J1979 native unit).
public enum OBDUnit: String, Sendable, Codable, CaseIterable {
    case celsius, percent, kilopascal, rpm, kilometersPerHour, degrees
    case gramsPerSecond, volts, seconds, kilometers, ratio, none

    public var symbol: String {
        switch self {
        case .celsius: return "°C"
        case .percent: return "%"
        case .kilopascal: return "kPa"
        case .rpm: return "rpm"
        case .kilometersPerHour: return "km/h"
        case .degrees: return "°"
        case .gramsPerSecond: return "g/s"
        case .volts: return "V"
        case .seconds: return "s"
        case .kilometers: return "km"
        case .ratio: return "λ"
        case .none: return ""
        }
    }
}

/// The user's display units (Settings > Units). Defaults are US: °F, mph, psi.
public struct UnitPreferences: Sendable, Codable, Equatable {
    public enum Temperature: String, Sendable, Codable, CaseIterable { case celsius, fahrenheit }
    public enum Speed: String, Sendable, Codable, CaseIterable { case kilometersPerHour, milesPerHour }
    public enum Pressure: String, Sendable, Codable, CaseIterable { case kilopascal, psi }

    public var temperature: Temperature
    public var speed: Speed
    public var pressure: Pressure

    public init(temperature: Temperature = .fahrenheit, speed: Speed = .milesPerHour, pressure: Pressure = .psi) {
        self.temperature = temperature
        self.speed = speed
        self.pressure = pressure
    }

    public static let us = UnitPreferences()
    public static let metric = UnitPreferences(temperature: .celsius, speed: .kilometersPerHour, pressure: .kilopascal)
}

/// A value converted for display, e.g. 195 "°F".
public struct DisplayValue: Sendable, Equatable {
    public var value: Double
    public var symbol: String
}

public enum UnitConverter {
    public static func display(_ value: Double, unit: OBDUnit, prefs: UnitPreferences) -> DisplayValue {
        switch unit {
        case .celsius where prefs.temperature == .fahrenheit:
            return DisplayValue(value: value * 9 / 5 + 32, symbol: "°F")
        case .kilometersPerHour where prefs.speed == .milesPerHour:
            return DisplayValue(value: value / 1.609344, symbol: "mph")
        case .kilometers where prefs.speed == .milesPerHour:
            return DisplayValue(value: value / 1.609344, symbol: "mi")
        case .kilopascal where prefs.pressure == .psi:
            return DisplayValue(value: value * 0.1450377, symbol: "psi")
        default:
            return DisplayValue(value: value, symbol: unit.symbol)
        }
    }

    /// Converts a display value back to the native unit (for thresholds entered by the user).
    public static func native(_ value: Double, unit: OBDUnit, prefs: UnitPreferences) -> Double {
        switch unit {
        case .celsius where prefs.temperature == .fahrenheit: return (value - 32) * 5 / 9
        case .kilometersPerHour where prefs.speed == .milesPerHour: return value * 1.609344
        case .kilometers where prefs.speed == .milesPerHour: return value * 1.609344
        case .kilopascal where prefs.pressure == .psi: return value / 0.1450377
        default: return value
        }
    }
}
