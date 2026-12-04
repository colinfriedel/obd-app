import Foundation

/// Estimated fuel burn for a car with no airflow sensor reading, by speed-density: manifold
/// pressure and intake temperature give the air density in the cylinders, RPM how fast it's
/// drawn in, and the air-fuel sensor how much fuel goes with it.
///
/// The constants are starting points. The pumped gallons at each fill-up scale the result
/// (``FuelTank/calibration``), so only the shape has to be right.
public enum FuelFlow {
    /// 2003 RSX, 2.0 L (both trims).
    public static let displacementLiters = 1.998
    /// Assumed share of the cylinder volume filled each intake stroke.
    public static let volumetricEfficiency = 0.80
    public static let stoichiometricRatio = 14.7
    public static let fuelGramsPerLiter = 745.0

    /// Lambda at or above this means no fuel is burning (the sensor tops out near 2.0), unless
    /// the manifold pressure shows the throttle is open again: lambda is the older sample.
    static let fuelCutLambda = 1.8
    static let throttleOpenMAP = 40.0
    /// Without a fresh lambda: vacuum deeper than idle (28 kPa on the RSX) with the engine
    /// spun by the wheels means the injectors are off.
    static let fuelCutMAP = 23.0
    static let fuelCutRPM = 1300.0

    /// Liters per hour, before calibration.
    public static func litersPerHour(mapKPa: Double, rpm: Double, intakeC: Double, lambda: Double?) -> Double {
        guard rpm > 300, mapKPa > 0 else { return 0 }
        if let lambda {
            if lambda >= fuelCutLambda, mapKPa < throttleOpenMAP { return 0 }
        } else if mapKPa < fuelCutMAP, rpm > fuelCutRPM {
            return 0
        }
        let airGramsPerLiter = mapKPa / (0.287 * (intakeC + 273.15))
        let litersOfAirPerHour = displacementLiters * volumetricEfficiency * rpm / 2 * 60
        let usable = lambda.flatMap { $0 >= fuelCutLambda ? nil : $0 } ?? 1
        let ratio = stoichiometricRatio * min(max(usable, 0.65), 1.4)
        return airGramsPerLiter * litersOfAirPerHour / ratio / fuelGramsPerLiter
    }
}

/// Adds up fuel and distance from live readings. Gaps in the data add nothing: they're made
/// up for from the odometer, not guessed at here.
public struct FuelAccumulator: Sendable {
    /// Longest time between samples that still counts as continuous driving.
    public static let maxGap: TimeInterval = 10
    /// How long RPM, intake temperature and lambda stay usable.
    static let rpmLife: TimeInterval = 6, intakeLife: TimeInterval = 120, lambdaLife: TimeInterval = 4

    public struct Increment: Sendable, Equatable {
        public var liters = 0.0
        public var km = 0.0
        public init(liters: Double = 0, km: Double = 0) { self.liters = liters; self.km = km }
        public var isZero: Bool { liters == 0 && km == 0 }
    }

    private var latest: [UInt8: (value: Double, time: Date)] = [:]
    private var lastFlow: (litersPerHour: Double, time: Date)?
    private var lastSpeed: (kmh: Double, time: Date)?

    public init() {}

    /// The last computed flow, uncalibrated.
    public var litersPerHour: Double? { lastFlow?.litersPerHour }

    /// Feeds one reading; returns the fuel and distance since the previous one of its kind.
    public mutating func add(pid: UInt8, value: Double, at time: Date) -> Increment {
        latest[pid] = (value, time)
        var out = Increment()
        switch pid {
        case 0x0B:
            guard let rpm = fresh(0x0C, Self.rpmLife, time) else { lastFlow = nil; return out }
            let flow = FuelFlow.litersPerHour(mapKPa: value, rpm: rpm,
                                              intakeC: fresh(0x0F, Self.intakeLife, time) ?? 25,
                                              lambda: fresh(0x34, Self.lambdaLife, time))
            if let last = lastFlow, let dt = step(last.time, time) {
                out.liters = (last.litersPerHour + flow) / 2 * dt / 3600
            }
            lastFlow = (flow, time)
        case 0x0D:
            if let last = lastSpeed, let dt = step(last.time, time) {
                out.km = (last.kmh + value) / 2 * dt / 3600
            }
            lastSpeed = (value, time)
        default:
            break
        }
        return out
    }

    /// Forgets recent samples (new connection, other car).
    public mutating func reset() { self = FuelAccumulator() }

    private func fresh(_ pid: UInt8, _ life: TimeInterval, _ now: Date) -> Double? {
        guard let s = latest[pid], abs(now.timeIntervalSince(s.time)) <= life else { return nil }
        return s.value
    }

    private func step(_ from: Date, _ to: Date) -> TimeInterval? {
        let dt = to.timeIntervalSince(from)
        return dt > 0 && dt <= Self.maxGap ? dt : nil
    }
}

/// Fuel and distance over the last few seconds, for a live economy readout. Steadier than one
/// reading's worth, still quick to follow the throttle.
public struct RecentFuel: Sendable {
    public static let window: TimeInterval = 15
    private var samples: [(time: Date, increment: FuelAccumulator.Increment)] = []

    public init() {}

    public mutating func add(_ i: FuelAccumulator.Increment, at time: Date) {
        guard !i.isZero else { return }
        samples.append((time, i))
        samples.removeAll { time.timeIntervalSince($0.time) > Self.window }
    }

    public mutating func reset() { samples = [] }

    /// What was burned and driven in the window before `now`; nil with no readings in it.
    public func total(now: Date) -> FuelAccumulator.Increment? {
        let recent = samples.filter { now.timeIntervalSince($0.time) <= Self.window }
        guard !recent.isEmpty else { return nil }
        return recent.reduce(into: FuelAccumulator.Increment()) {
            $0.liters += $1.increment.liters
            $0.km += $1.increment.km
        }
    }
}
