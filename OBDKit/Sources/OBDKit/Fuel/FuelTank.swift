import Foundation

/// What's left in the tank: full at the last full fill-up, less the estimated burn since.
///
/// Keeps a history of what was burned and when, and works everything out from that and the
/// fill-ups, so a fill-up that's logged late, edited or removed (in Dipstick) just changes the
/// answer. The gallons pumped at each full tank calibrate the estimate. Liters and kilometers.
public struct FuelTank: Codable, Sendable, Equatable {
    public struct FillUp: Codable, Sendable, Equatable, Identifiable {
        public var id: String
        public var date: Date
        public var liters: Double
        public var odometerKm: Double?
        public var isFull: Bool

        public init(id: String = UUID().uuidString, date: Date, liters: Double, odometerKm: Double? = nil, isFull: Bool) {
            self.id = id
            self.date = date
            self.liters = liters
            self.odometerKm = odometerKm
            self.isFull = isFull
        }
    }

    /// A drive recorded elsewhere (Dipstick's GPS trips), for miles this app didn't see.
    public struct Trip: Codable, Sendable, Equatable {
        public var start: Date, end: Date, km: Double
        public init(start: Date, end: Date, km: Double) { self.start = start; self.end = end; self.km = km }
    }

    public struct OdometerReading: Codable, Sendable, Equatable {
        public var km: Double, date: Date
        public init(km: Double, date: Date) { self.km = km; self.date = date }
    }

    /// Up to five minutes of driving this app measured.
    private struct Stretch: Codable, Equatable {
        var start: Date, end: Date
        var liters: Double, km: Double
        var middle: Date { start.addingTimeInterval(end.timeIntervalSince(start) / 2) }
    }

    /// What a full fill-up said about the tank before it.
    public struct TankCheck: Sendable, Equatable {
        public var litersPerKm: Double
        /// How far off the estimate was (+0.06 = it counted 6 % too much), before this fill-up
        /// corrected it; nil when too little of the tank was seen to tell.
        public var estimateError: Double?
    }

    public enum FillUpError: Error, Equatable {
        case badAmount, firstMustBeFull, odometerTooLow
    }

    /// Used until the car's own economy is known: 25 mpg.
    public static let assumedLitersPerKm = 0.094
    /// Share of the miles between fill-ups the app must have seen to learn from them.
    public static let minimumCoverage = 0.6
    /// 8 to 78 mpg. Anything else is a mistyped odometer or a forgotten fill-up.
    static let plausibleEconomy = 0.03...0.3
    /// Farther than one tank plus some partial fill-ups could take it: a typo.
    static let farthestOnATank = 1600.0
    private static let stretchLength: TimeInterval = 300
    private static let keepHistory: TimeInterval = 200 * 86_400

    public var capacityLiters: Double { didSet { recalculate() } }
    /// Kept back from the range so it doesn't promise the last drop (1 gallon).
    public var reserveLiters = 3.785
    /// In the order they happened.
    public private(set) var fillUps: [FillUp] = []
    public private(set) var trips: [Trip] = []
    public private(set) var odometer: OdometerReading?
    /// Dipstick's odometer when last read: only a change there replaces one entered here.
    private var dipstickOdometerKm: Double?
    /// When this app began measuring drives.
    public let countingSince: Date
    private var stretches: [Stretch] = []

    // Worked out by recalculate(), not saved.
    private struct Results: Equatable {
        var calibration = 1.0
        var checks: [String: TankCheck] = [:]
        var lastFull: FillUp?
        var rawLiters = 0.0, trackedKm = 0.0, missedKm = 0.0, addedSinceFull = 0.0
        var litersPerKm = FuelTank.assumedLitersPerKm
        var isEconomyAssumed = true
        var recentErrors: [Double] = []
        var checkedTanks = 0
        var odometerKm: Double?
        var odometerReading: OdometerReading?
        var kmSinceReading = 0.0
        var distanceCalibration = 1.0
        var checkedLegs = 0
    }
    private var results = Results()

    private enum CodingKeys: String, CodingKey {
        case capacityLiters, reserveLiters, fillUps, trips, odometer, dipstickOdometerKm, countingSince, stretches
    }

    public init(capacityLiters: Double = 50, countingSince: Date = Date()) {
        self.capacityLiters = capacityLiters
        self.countingSince = countingSince
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        capacityLiters = try c.decode(Double.self, forKey: .capacityLiters)
        reserveLiters = try c.decode(Double.self, forKey: .reserveLiters)
        fillUps = try c.decode([FillUp].self, forKey: .fillUps)
        trips = try c.decode([Trip].self, forKey: .trips)
        odometer = try c.decodeIfPresent(OdometerReading.self, forKey: .odometer)
        dipstickOdometerKm = try c.decodeIfPresent(Double.self, forKey: .dipstickOdometerKm)
        countingSince = try c.decode(Date.self, forKey: .countingSince)
        stretches = try c.decode([Stretch].self, forKey: .stretches)
        recalculate()
    }

    // MARK: Reading it

    /// Whether there's a full fill-up to count from.
    public var isTracking: Bool { results.lastFull != nil }
    public var lastFull: FillUp? { results.lastFull }
    public func check(for fillUp: FillUp) -> TankCheck? { results.checks[fillUp.id] }

    /// Scales the raw estimate to what was really pumped.
    public var calibration: Double { results.calibration }
    /// Economy of the last three measured tanks, leaning toward this tank as it gets longer.
    public var litersPerKm: Double { results.litersPerKm }
    public var isEconomyAssumed: Bool { results.isEconomyAssumed }
    /// Tanks the estimate has been checked against.
    public var checkedTanks: Int { results.checkedTanks }

    /// Fuel burned since the last full fill-up, miles the app didn't see included.
    public var usedLiters: Double { results.rawLiters * results.calibration + results.missedKm * results.litersPerKm }
    /// Kilometers since the last full fill-up, and how many of those the app didn't see.
    public var kmSinceFull: Double { results.trackedKm + results.missedKm }
    public var missedKm: Double { results.missedKm }

    public var remainingLiters: Double? {
        isTracking ? min(max(capacityLiters + results.addedSinceFull - usedLiters, 0), capacityLiters) : nil
    }

    // MARK: Odometer

    /// The odometer now: the latest real reading (a fill-up, Dipstick, or one entered here)
    /// plus the distance driven since, from this app's count (corrected by
    /// ``distanceCalibration``) and Dipstick's trips for drives it didn't see. Nil without a
    /// reading to start from.
    public var estimatedOdometerKm: Double? { results.odometerKm }
    /// The reading the estimate counts from.
    public var odometerReading: OdometerReading? { results.odometerReading }
    /// Distance added to that reading.
    public var kmSinceOdometerReading: Double { results.kmSinceReading }
    /// Odometer distance per kilometer this app counted, learned between fill-ups with an
    /// odometer (the car reports speed in whole km/h, so the count runs a little off).
    public var distanceCalibration: Double { results.distanceCalibration }
    /// Stretches between fill-ups the distance count has been checked against.
    public var checkedOdometerLegs: Int { results.checkedLegs }
    /// Distance count corrections outside this are a missed drive or a typo, not the count.
    static let plausibleDistanceFactor = 0.93...1.07
    /// Share of a stretch that may come from Dipstick's trips and still teach the count.
    static let maxTripShare = 0.02

    /// Distance left before the reserve.
    public var rangeKm: Double? {
        remainingLiters.map { max($0 - reserveLiters, 0) / litersPerKm }
    }

    /// The tank was filled before this app began measuring, so early drives count only as far
    /// as trips and the odometer show them.
    public var startedBeforeCounting: Bool {
        results.lastFull.map { $0.date < countingSince } ?? false
    }

    /// Likely error as a share of fuel used: a cautious guess until two tanks have been
    /// checked, then what those checks actually showed.
    public var errorShare: Double {
        let errors = results.recentErrors.map(abs)
        switch errors.count {
        case 0: return 0.25
        case 1: return 0.15
        default: return max(0.05, errors.reduce(0, +) / Double(errors.count))
        }
    }

    /// Never below a liter: two fill-ups to the click don't match more closely than that.
    /// Wider (2 gallons) for a tank this app only saw part of.
    public var plusMinusLiters: Double { max(startedBeforeCounting ? 7.6 : 1, usedLiters * errorShare) }

    // MARK: Changing it

    /// Fuel and distance measured up to `time`.
    public mutating func add(_ i: FuelAccumulator.Increment, at time: Date) {
        guard !i.isZero else { return }
        if let last = stretches.last, time >= last.start, time.timeIntervalSince(last.start) < Self.stretchLength,
           time.timeIntervalSince(last.end) < 60 {
            stretches[stretches.count - 1].end = time
            stretches[stretches.count - 1].liters += i.liters
            stretches[stretches.count - 1].km += i.km
        } else {
            stretches.removeAll { time.timeIntervalSince($0.end) > Self.keepHistory }
            stretches.append(Stretch(start: time, end: time, liters: i.liters, km: i.km))
        }
        recalculate()
    }

    /// Replaces the fill-ups and trips with what Dipstick has now.
    public mutating func setRecords(fillUps: [FillUp], trips: [Trip], odometer: OdometerReading?) {
        self.fillUps = Self.ordered(fillUps)
        self.trips = trips.sorted { $0.start < $1.start }
        // The same reading again doesn't make it newer.
        if let odometer, odometer.km != dipstickOdometerKm {
            self.odometer = odometer
            dipstickOdometerKm = odometer.km
        }
        recalculate()
    }

    /// Logs a fill-up here (without Dipstick).
    public mutating func fill(liters: Double, isFull: Bool, odometerKm: Double? = nil, at date: Date = Date()) throws {
        guard liters > 0, liters <= capacityLiters * 1.15 else { throw FillUpError.badAmount }
        guard isFull || isTracking else { throw FillUpError.firstMustBeFull }
        if let odo = odometerKm, let last = fillUps.compactMap(\.odometerKm).last, odo < last { throw FillUpError.odometerTooLow }
        fillUps.append(FillUp(date: date, liters: liters, odometerKm: odometerKm, isFull: isFull))
        if let odometerKm { odometer = OdometerReading(km: odometerKm, date: date) }
        recalculate()
    }

    public mutating func undoLastFill() {
        guard !fillUps.isEmpty else { return }
        fillUps.removeLast()
        recalculate()
    }

    /// The odometer right now: corrects the odometer estimate, and shows miles driven without
    /// the app since the last full fill-up. False when it's lower than an earlier reading, or
    /// implausibly far past it (a typo).
    @discardableResult
    public mutating func updateOdometer(km: Double, at date: Date = Date()) -> Bool {
        let highest = readings.map(\.km).max()
        if let highest { guard km >= highest, km - highest <= Self.farthestOnATank * 5 else { return false } }
        guard km > 0 else { return false }
        odometer = OdometerReading(km: km, date: date)
        recalculate()
        return true
    }

    // MARK: Working it out

    /// By odometer where every fill-up has one (dates get entered late), otherwise by date.
    private static func ordered(_ fills: [FillUp]) -> [FillUp] {
        fills.allSatisfy { $0.odometerKm != nil }
            ? fills.sorted { ($0.odometerKm ?? 0, $0.date) < ($1.odometerKm ?? 0, $1.date) }
            : fills.sorted { $0.date < $1.date }
    }

    private func tracked(from: Date, to: Date) -> (liters: Double, km: Double) {
        stretches.reduce(into: (0, 0)) { sum, s in
            if s.middle >= from, s.middle < to { sum.0 += s.liters; sum.1 += s.km }
        }
    }

    private mutating func recalculate() {
        var r = Results()
        var economies: [Double] = []
        var errors: [Double] = []
        var pumped = 0.0
        for fill in fillUps {
            guard fill.isFull else { pumped += fill.liters; continue }
            if let last = r.lastFull, let from = last.odometerKm, let to = fill.odometerKm, to - from > 80 {
                let burned = pumped + fill.liters, km = to - from
                if Self.plausibleEconomy.contains(burned / km) {
                    var check = TankCheck(litersPerKm: burned / km)
                    economies.append(check.litersPerKm)
                    // Compare like with like: the share of the fuel burned on miles the app saw.
                    let seen = fill.date > countingSince ? tracked(from: last.date, to: fill.date) : (liters: 0, km: 0)
                    let coverage = seen.km / km
                    if coverage >= Self.minimumCoverage, coverage <= 1.1, seen.liters > 0 {
                        let actual = burned * min(coverage, 1)
                        let factor = actual / seen.liters
                        if (0.4...2.5).contains(factor) {
                            check.estimateError = seen.liters * r.calibration / actual - 1
                            r.calibration = errors.isEmpty ? factor : (r.calibration + factor) / 2
                            errors.append(check.estimateError ?? 0)
                        }
                    }
                    r.checks[fill.id] = check
                }
            }
            r.lastFull = fill
            pumped = 0
        }
        r.checkedTanks = errors.count
        r.recentErrors = Array(errors.suffix(3))
        if let full = r.lastFull {
            r.addedSinceFull = pumped
            (r.rawLiters, r.trackedKm) = tracked(from: full.date, to: .distantFuture)
            r.missedKm = max(missedFromTrips(since: full.date), missedFromOdometer(since: full))
        }
        let measured = economies.suffix(3)
        let history = measured.isEmpty ? nil : measured.reduce(0, +) / Double(measured.count)
        let current = r.trackedKm >= 30 && r.rawLiters > 0 ? r.rawLiters * r.calibration / r.trackedKm : nil
        switch (history, current) {
        case let (h?, c?):
            let w = r.trackedKm / (r.trackedKm + 250)
            r.litersPerKm = h * (1 - w) + c * w
        case let (h?, nil): r.litersPerKm = h
        case let (nil, c?): r.litersPerKm = min(max(c, 0.03), 0.4)
        default: break
        }
        r.isEconomyAssumed = history == nil && current == nil
        countOdometer(into: &r)
        results = r
    }

    /// Every odometer reading: fill-ups that have one, and the latest from Dipstick or here.
    /// Dipstick's is dated when this app first saw it, so when it's no higher than a fill-up
    /// it's that fill-up's reading again, and the fill-up's own date is the right one.
    private var readings: [OdometerReading] {
        let fills = fillUps.compactMap { f in f.odometerKm.map { OdometerReading(km: $0, date: f.date) } }
        guard let odometer, odometer.km > (fills.map(\.km).max() ?? 0) else { return fills }
        return fills + [odometer]
    }

    private func countOdometer(into r: inout Results) {
        // Learn the distance correction from fill-ups with an odometer that the app saw
        // nearly all of the driving between.
        let marks = fillUps.filter { $0.odometerKm != nil && $0.date > countingSince }.sorted { $0.date < $1.date }
        var factors: [Double] = []
        for (a, b) in zip(marks, marks.dropFirst()) {
            guard let from = a.odometerKm, let to = b.odometerKm, to - from > 80, to - from <= Self.farthestOnATank else { continue }
            let actual = to - from
            let seen = tracked(from: a.date, to: b.date).km
            let viaTrips = missedFromTrips(since: a.date, until: b.date)
            guard seen > 0, viaTrips <= actual * Self.maxTripShare else { continue }
            let factor = (actual - viaTrips) / seen
            if Self.plausibleDistanceFactor.contains(factor) { factors.append(factor) }
        }
        let recent = factors.suffix(3)
        r.distanceCalibration = recent.isEmpty ? 1 : recent.reduce(0, +) / Double(recent.count)
        r.checkedLegs = factors.count

        // Count from the latest reading; never below the highest one.
        let all = readings
        guard let latest = all.max(by: { ($0.date, $0.km) < ($1.date, $1.km) }) else { return }
        let since = tracked(from: latest.date, to: .distantFuture).km * r.distanceCalibration
            + missedFromTrips(since: latest.date)
        r.odometerReading = latest
        r.kmSinceReading = since
        r.odometerKm = max(latest.km + since, all.map(\.km).max() ?? 0)
    }

    private func missedFromTrips(since full: Date, until end: Date = .distantFuture) -> Double {
        // Each stretch can account for one trip only.
        var remaining = stretches.filter { $0.middle >= full && $0.middle < end }
        var missed = 0.0
        for trip in trips where trip.end > full && trip.start < end {
            // A trip with the fuel stop in the middle counts from the stop on.
            let from = max(trip.start, full)
            let length = trip.end.timeIntervalSince(trip.start)
            let km = length > 0 ? trip.km * min(trip.end, end).timeIntervalSince(from) / length : trip.km
            let window = from.addingTimeInterval(-300)...trip.end.addingTimeInterval(300)
            let seen = remaining.filter { window.contains($0.middle) }.reduce(0) { $0 + $1.km }
            remaining.removeAll { window.contains($0.middle) }
            // GPS and the speed sensor never agree exactly.
            if km - seen > max(0.5, km * 0.1) { missed += km - seen }
        }
        return missed
    }

    private func missedFromOdometer(since full: FillUp) -> Double {
        guard let reading = odometer, let from = full.odometerKm, reading.date >= full.date,
              reading.km > from, reading.km - from <= Self.farthestOnATank else { return 0 }
        let missed = reading.km - from - tracked(from: full.date, to: reading.date).km
        return missed > 1.6 ? missed : 0   // less is just whole-mile rounding
    }
}
