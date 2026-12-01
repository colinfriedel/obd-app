import Foundation

/// The fuel log Dipstick shares through its app group (`FuelLogShare` there). Read only.
public struct DipstickFuelLog: Decodable, Sendable, Equatable {
    public static let appGroup = "group.com.colinfriedel.Dipstick"
    public static let fileName = "fuel-log.json"

    public struct Car: Decodable, Sendable, Equatable, Identifiable {
        public var id: String
        public var name: String
        public var yearMakeModel: String
        public var odometerMiles: Int
        public var fillUps: [FillUp]
        public var trips: [Trip]

        /// Opens Dipstick at the pump scanner for this car.
        public var fillUpURL: URL? {
            var c = URLComponents()
            c.scheme = "dipstick"
            c.host = "fillup"
            c.queryItems = [URLQueryItem(name: "car", value: id)]
            return c.url
        }
    }

    public struct FillUp: Decodable, Sendable, Equatable {
        public var id: String
        public var date: Date
        public var odometerMiles: Int
        public var gallons: Double
        public var isFullTank: Bool
    }

    public struct Trip: Decodable, Sendable, Equatable {
        public var start: Date
        public var end: Date
        public var miles: Double
    }

    public var version: Int
    public var exportedAt: Date
    public var cars: [Car]

    public init(data: Data) throws {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        self = try decoder.decode(Self.self, from: data)
    }

    /// The chosen car, or else the only RSX (a restored Dipstick backup changes its IDs).
    public func car(preferring id: String?) -> Car? {
        if let car = cars.first(where: { $0.id == id }) { return car }
        let matches = cars.filter { "\($0.name) \($0.yearMakeModel)".localizedCaseInsensitiveContains("RSX") }
        return matches.count == 1 ? matches[0] : nil
    }
}

extension FuelTank {
    /// Takes the fill-ups, trips and odometer from a Dipstick car (miles and gallons there).
    public mutating func setRecords(from car: DipstickFuelLog.Car, exportedAt: Date) {
        let km = 1.609344, liters = 3.785411784
        setRecords(
            fillUps: car.fillUps.filter { $0.gallons > 0 }.map {
                FillUp(id: $0.id, date: $0.date, liters: $0.gallons * liters,
                       odometerKm: $0.odometerMiles > 0 ? Double($0.odometerMiles) * km : nil, isFull: $0.isFullTank)
            },
            trips: car.trips.map { Trip(start: $0.start, end: $0.end, km: $0.miles * km) },
            odometer: car.odometerMiles > 0 ? OdometerReading(km: Double(car.odometerMiles) * km, date: exportedAt) : nil)
    }
}
