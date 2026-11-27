import Foundation

/// Plain-English text for a trouble code.
public struct DTCInfo: Sendable, Equatable {
    public enum Confidence: String, Sendable, Codable {
        /// Generic SAE code with standard wording.
        case high
        /// Manufacturer code from secondary sources; confirm in the service manual.
        case medium
        /// Not in the table; only the code's category is known.
        case categoryOnly
    }

    public let code: DTC
    public let description: String
    public let likelyCauses: [String]
    public let confidence: Confidence
}

/// Looks up trouble code text from the bundled `dtc_codes.json`.
/// Unknown codes fall back to a category description from the code's structure.
public struct DTCDatabase: Sendable {
    private struct Entry: Decodable {
        let description: String
        let causes: [String]
        let confidence: DTCInfo.Confidence
    }
    private struct File: Decodable { let codes: [String: Entry] }

    private let entries: [String: Entry]

    /// The bundled code list.
    static var resourceURL: URL? { Bundle.module.url(forResource: "dtc_codes", withExtension: "json") }

    public static let shared: DTCDatabase = {
        guard let url = resourceURL,
              let data = try? Data(contentsOf: url),
              let db = try? DTCDatabase(json: data) else {
            assertionFailure("dtc_codes.json missing or invalid")
            return DTCDatabase(entries: [:])
        }
        return db
    }()

    public init(json: Data) throws {
        entries = try JSONDecoder().decode(File.self, from: json).codes
    }

    private init(entries: [String: Entry]) { self.entries = entries }

    public var count: Int { entries.count }

    public func info(for code: DTC) -> DTCInfo {
        if let e = entries[code.code] {
            return DTCInfo(code: code, description: e.description, likelyCauses: e.causes, confidence: e.confidence)
        }
        return DTCInfo(code: code, description: Self.category(for: code), likelyCauses: [], confidence: .categoryOnly)
    }

    /// A description from the code structure alone (SAE J2012 groupings).
    public static func category(for code: DTC) -> String {
        if code.isManufacturerSpecific {
            let system: String
            switch code.system {
            case .powertrain: system = "powertrain"
            case .chassis: system = "chassis (e.g. ABS)"
            case .body: system = "body (e.g. SRS/airbag)"
            case .network: system = "network communication"
            }
            return "Manufacturer-specific \(system) code; see the service manual"
        }
        switch code.system {
        case .chassis: return "Generic chassis code (brakes, steering, suspension)"
        case .body: return "Generic body code (airbags, climate, lighting)"
        case .network: return "Generic network communication code"
        case .powertrain: break
        }
        let chars = Array(code.code)
        switch chars[2] {
        case "0", "1": return "Fuel and air metering"
        case "2": return "Fuel and air metering (injector circuit)"
        case "3": return "Ignition system or misfire"
        case "4": return "Auxiliary emission controls"
        case "5": return "Vehicle speed, idle control or auxiliary inputs"
        case "6": return "Computer or output circuit"
        case "7", "8", "9": return "Transmission"
        default: return "Powertrain code"
        }
    }
}
