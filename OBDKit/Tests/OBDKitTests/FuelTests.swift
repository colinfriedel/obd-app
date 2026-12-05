import Foundation
import Testing
@testable import OBDKit

@Suite struct FuelFlowTests {
    @Test func realWarmIdleIsPlausible() {
        // The one real sample with every input (rsx-3-warm-idle): 28 kPa, 700 rpm, 36 °C, λ 1.006.
        let lph = FuelFlow.litersPerHour(mapKPa: 28, rpm: 700.25, intakeC: 36, lambda: 1.006)
        #expect((0.6...1.5).contains(lph))   // 0.16-0.4 gal/h, normal for a 2.0 L at warm idle
    }

    @Test func cruiseIsPlausible() {
        let lph = FuelFlow.litersPerHour(mapKPa: 45, rpm: 3000, intakeC: 30, lambda: 1)
        #expect((5...12).contains(lph))
    }

    @Test func noFuelWhenCutOrStopped() {
        #expect(FuelFlow.litersPerHour(mapKPa: 20, rpm: 2500, intakeC: 30, lambda: 2.0) == 0)
        #expect(FuelFlow.litersPerHour(mapKPa: 20, rpm: 2500, intakeC: 30, lambda: nil) == 0)
        #expect(FuelFlow.litersPerHour(mapKPa: 28, rpm: 700, intakeC: 30, lambda: nil) > 0)   // idle isn't a cut
        #expect(FuelFlow.litersPerHour(mapKPa: 70, rpm: 2500, intakeC: 30, lambda: 2.0) > 0)   // back on the gas
        #expect(FuelFlow.litersPerHour(mapKPa: 100, rpm: 0, intakeC: 30, lambda: nil) == 0)
    }

    @Test func integratesAndSkipsGaps() {
        var a = FuelAccumulator()
        let t0 = Date(timeIntervalSince1970: 1_000_000)
        var liters = 0.0, km = 0.0
        func feed(_ s: Double) {
            for (pid, v) in [(UInt8(0x0C), 3000.0), (0x0F, 30), (0x34, 1), (0x0B, 45), (0x0D, 100)] {
                let i = a.add(pid: pid, value: v, at: t0.addingTimeInterval(s))
                liters += i.liters; km += i.km
            }
        }
        for s in 0...60 { feed(Double(s)) }
        #expect(abs(km - 100.0 / 60) < 0.001)
        let expected = FuelFlow.litersPerHour(mapKPa: 45, rpm: 3000, intakeC: 30, lambda: 1) / 60
        #expect(abs(liters - expected) < 0.0001)
        feed(3600)   // an hour with no data adds nothing
        #expect(abs(km - 100.0 / 60) < 0.001)
        #expect(abs(liters - expected) < 0.0001)
    }

    @Test func staleRPMStopsCounting() {
        var a = FuelAccumulator()
        let t0 = Date(timeIntervalSince1970: 0)
        _ = a.add(pid: 0x0C, value: 3000, at: t0)
        _ = a.add(pid: 0x0B, value: 45, at: t0)
        let r1 = a.add(pid: 0x0B, value: 45, at: t0.addingTimeInterval(5)).liters
        #expect(r1 > 0)
        let r2 = a.add(pid: 0x0B, value: 45, at: t0.addingTimeInterval(9)).liters
        #expect(r2 == 0)
    }
}

@Suite struct FuelTankTests {
    static let t0 = Date(timeIntervalSince1970: 1_790_000_000)
    /// Hours after t0.
    func at(_ h: Double) -> Date { Self.t0.addingTimeInterval(h * 3600) }
    func inc(_ l: Double, _ km: Double) -> FuelAccumulator.Increment { .init(liters: l, km: km) }
    func tank() -> FuelTank { FuelTank(capacityLiters: 50, countingSince: Self.t0.addingTimeInterval(-60)) }
    func near(_ a: Double?, _ b: Double) -> Bool { a.map { abs($0 - b) < 0.0001 } ?? false }

    @Test func needsAFullTankFirst() throws {
        var t = tank()
        t.add(inc(5, 50), at: at(0))
        #expect(t.remainingLiters == nil && t.rangeKm == nil)
        #expect(throws: FuelTank.FillUpError.firstMustBeFull) { try t.fill(liters: 10, isFull: false, at: at(1)) }
        #expect(throws: FuelTank.FillUpError.badAmount) { try t.fill(liters: 90, isFull: true, at: at(1)) }
        try t.fill(liters: 30, isFull: true, at: at(1))
        #expect(t.remainingLiters == 50)
        #expect(t.usedLiters == 0)
        t.add(inc(10, 100), at: at(2))
        #expect(near(t.remainingLiters, 40))
        #expect(near(t.rangeKm, (40 - 3.785) / 0.1))
    }

    @Test func calibratesFromPumpedFuel() throws {
        var t = tank()
        try t.fill(liters: 30, isFull: true, odometerKm: 1000, at: at(0))
        t.add(inc(20, 400), at: at(1))                                        // estimate says 20 L…
        try t.fill(liters: 25, isFull: true, odometerKm: 1400, at: at(2))     // …pump says 25 L
        #expect(near(t.calibration, 1.25))
        #expect(near(t.check(for: t.fillUps.last!)?.estimateError, -0.2))
        #expect(near(t.litersPerKm, 0.0625))
        t.add(inc(8, 1), at: at(3))
        #expect(near(t.remainingLiters, 40))
    }

    @Test func missedMilesDontSpoilCalibration() throws {
        var t = tank()
        try t.fill(liters: 30, isFull: true, odometerKm: 1000, at: at(0))
        t.add(inc(20, 300), at: at(1))                                        // app saw 300 of 400 km
        try t.fill(liters: 32, isFull: true, odometerKm: 1400, at: at(2))
        #expect(near(t.calibration, 24.0 / 20))
        // Too few miles seen: economy learned, calibration left alone.
        t.add(inc(5, 100), at: at(3))
        try t.fill(liters: 30, isFull: true, odometerKm: 1800, at: at(4))
        #expect(near(t.calibration, 1.2))
        let check = try #require(t.check(for: t.fillUps.last!))
        #expect(check.estimateError == nil)
    }

    @Test func mistypedOdometerTeachesNothing() throws {
        var t = tank()
        try t.fill(liters: 30, isFull: true, odometerKm: 1.6, at: at(0))
        t.add(inc(20, 300), at: at(1))
        let updated = t.updateOdometer(km: 240_000, at: at(2))
        #expect(!updated)
        try t.fill(liters: 30, isFull: true, odometerKm: 240_000, at: at(3))
        #expect(t.calibration == 1 && t.check(for: t.fillUps.last!) == nil)
    }

    @Test func noOdometerMeansNoCalibration() throws {
        var t = tank()
        try t.fill(liters: 30, isFull: true, at: at(0))
        t.add(inc(20, 300), at: at(1))
        try t.fill(liters: 40, isFull: true, at: at(2))
        #expect(t.calibration == 1)
    }

    @Test func odometerFillsInMissedMiles() throws {
        var t = tank()
        try t.fill(liters: 30, isFull: true, at: at(0))
        let blind = t.updateOdometer(km: 500, at: at(1))
        #expect(blind)                                                         // a reading for the odometer…
        #expect(t.missedKm == 0)                                               // …but nothing to compare the tank with
        try t.fill(liters: 30, isFull: true, odometerKm: 1000, at: at(2))
        t.add(inc(10, 100), at: at(3))
        let ok = t.updateOdometer(km: 1150, at: at(4))
        #expect(ok)
        #expect(near(t.remainingLiters, 35))                                   // 50 missed km at 0.1 L/km
        t.add(inc(5, 50), at: at(5))                                           // later driving isn't "missed"
        #expect(near(t.missedKm, 50))
        #expect(near(t.remainingLiters, 30))
        #expect(throws: FuelTank.FillUpError.odometerTooLow) { try t.fill(liters: 5, isFull: true, odometerKm: 900, at: at(6)) }
    }

    @Test func partialFillAddsWithoutResetting() throws {
        var t = tank()
        try t.fill(liters: 30, isFull: true, odometerKm: 1000, at: at(0))
        t.add(inc(30, 300), at: at(1))
        try t.fill(liters: 10, isFull: false, at: at(2))
        #expect(near(t.remainingLiters, 30))
        t.add(inc(10, 100), at: at(3))
        try t.fill(liters: 30, isFull: true, odometerKm: 1400, at: at(4))
        #expect(near(t.calibration, 1))                                        // 40 pumped, 40 estimated
    }

    @Test func lateAndRemovedFillUpsJustChangeTheAnswer() throws {
        var t = tank()
        try t.fill(liters: 30, isFull: true, odometerKm: 1000, at: at(0))
        t.add(inc(20, 400), at: at(1))
        t.add(inc(3, 50), at: at(3))
        let before = t.remainingLiters
        // Filled at hour 2, entered at hour 4: only the 3 L after it count.
        let late = t.fillUps + [.init(date: at(2), liters: 20, odometerKm: 1400, isFull: true)]
        t.setRecords(fillUps: late, trips: [], odometer: nil)
        #expect(near(t.remainingLiters, 47))
        t.undoLastFill()
        #expect(t.remainingLiters == before)
    }

    @Test func tripsFillInDrivesTheAppMissed() throws {
        var t = tank()
        let fill = FuelTank.FillUp(date: at(0), liters: 30, odometerKm: 1000, isFull: true)
        // One drive seen by both (GPS reads 2 % high), one only by Dipstick, one before the fill-up.
        for m in 0..<30 { t.add(inc(0.1, 1), at: at(1).addingTimeInterval(Double(m) * 60)) }
        t.setRecords(fillUps: [fill], trips: [
            .init(start: at(-3), end: at(-2), km: 60),
            .init(start: at(1), end: at(1.5), km: 30.6),
            .init(start: at(5), end: at(6), km: 70),
        ], odometer: nil)
        #expect(near(t.missedKm, 70))
        #expect(near(t.kmSinceFull, 100))
        #expect(near(t.litersPerKm, 0.1))
        #expect(near(t.remainingLiters, 40))
        // The odometer agrees, so nothing is counted twice.
        t.setRecords(fillUps: [fill], trips: t.trips, odometer: .init(km: 1100, date: at(7)))
        #expect(near(t.missedKm, 70))
    }

    @Test func tripWithTheFuelStopInTheMiddle() {
        var t = tank()
        t.setRecords(fillUps: [.init(date: at(1), liters: 30, odometerKm: 1000, isFull: true)],
                     trips: [.init(start: at(0), end: at(4), km: 200)], odometer: nil)
        #expect(near(t.missedKm, 150))
    }

    @Test func sameOdometerAgainIsntNewer() {
        var t = tank()
        let fill = FuelTank.FillUp(date: at(0), liters: 30, odometerKm: 1000, isFull: true)
        t.setRecords(fillUps: [fill], trips: [], odometer: .init(km: 1050, date: at(1)))
        t.add(inc(3, 30), at: at(2))
        t.setRecords(fillUps: [fill], trips: [], odometer: .init(km: 1050, date: at(9)))
        #expect(near(t.missedKm, 50))
        #expect(near(t.kmSinceFull, 80))
    }

    @Test func odometerEnteredHereSurvivesADipstickUpdate() {
        var t = tank()
        let fill = FuelTank.FillUp(date: at(0), liters: 30, odometerKm: 1000, isFull: true)
        t.setRecords(fillUps: [fill], trips: [], odometer: .init(km: 1000, date: at(1)))
        t.updateOdometer(km: 1080, at: at(2))
        t.setRecords(fillUps: [fill], trips: [], odometer: .init(km: 1000, date: at(3)))
        #expect(near(t.missedKm, 80))
        t.setRecords(fillUps: [fill], trips: [], odometer: .init(km: 1100, date: at(4)))
        #expect(near(t.missedKm, 100))
    }

    @Test func oldTankSaysItStartedEarly() {
        var t = tank()
        t.setRecords(fillUps: [.init(date: at(-50), liters: 30, odometerKm: 1000, isFull: true)], trips: [], odometer: nil)
        #expect(t.startedBeforeCounting)
        #expect(t.plusMinusLiters > 7)
    }

    @Test func survivesSaving() throws {
        var t = tank()
        try t.fill(liters: 30, isFull: true, odometerKm: 1000, at: at(0))
        t.add(inc(12, 130), at: at(1))
        let back = try JSONDecoder().decode(FuelTank.self, from: JSONEncoder().encode(t))
        #expect(near(back.remainingLiters, t.remainingLiters!))
        #expect(back.litersPerKm == t.litersPerKm && back.fillUps == t.fillUps)
    }

    @Test func errorNarrowsAsTanksAreChecked() throws {
        var t = tank()
        try t.fill(liters: 30, isFull: true, odometerKm: 1000, at: at(0))
        #expect(t.errorShare == 0.25)
        for i in 1...3 {
            t.add(inc(20, 400), at: at(Double(i) - 0.5))
            try t.fill(liters: 20, isFull: true, odometerKm: 1000 + 400 * Double(i), at: at(Double(i)))
        }
        #expect(t.errorShare == 0.05)
    }
}

@Suite struct DipstickFuelLogTests {
    /// As Dipstick's FuelLogShare writes it.
    static let json = #"{"version":1,"exportedAt":"2026-12-01T20:00:00Z","cars":[{"id":"a+/=","name":"Civic","yearMakeModel":"2010 Honda Civic","odometerMiles":90000,"fillUps":[],"trips":[]},{"id":"abc","name":"Red car","yearMakeModel":"2003 Acura RSX","odometerMiles":150300,"fillUps":[{"id":"1","date":"2026-11-20T18:00:00Z","odometerMiles":149900,"gallons":10.4,"isFullTank":true},{"id":"2","date":"2026-11-28T18:00:00Z","odometerMiles":150200,"gallons":10,"isFullTank":true}],"trips":[{"start":"2026-11-29T18:00:00Z","end":"2026-11-29T19:00:00Z","miles":40}]}]}"#

    @Test func readsDipsticksFile() throws {
        let log = try DipstickFuelLog(data: Data(Self.json.utf8))
        let car = try #require(log.car(preferring: nil))
        #expect(car.name == "Red car")
        #expect(log.car(preferring: "a+/=")?.name == "Civic")
        #expect(log.car(preferring: "gone")?.id == "abc")
        #expect(car.fillUpURL?.absoluteString == "dipstick://fillup?car=abc")
        var t = FuelTank(capacityLiters: 49.97, countingSince: log.exportedAt)
        t.setRecords(from: car, exportedAt: log.exportedAt)
        #expect(abs(3.785411784 / t.litersPerKm / 1.609344 - 30) < 0.001)   // 300 mi on 10 gal
        #expect(abs(t.kmSinceFull / 1.609344 - 100) < 0.001)                // odometer: 100 mi, trips only 40
        #expect(abs(t.usedLiters / 3.785411784 - 100.0 / 30) < 0.001)
        #expect(t.startedBeforeCounting)
    }

    @Test func noGuessingBetweenTwoRSXs() throws {
        var log = try DipstickFuelLog(data: Data(Self.json.utf8))
        log.cars[0].name = "Other RSX"
        #expect(log.car(preferring: nil) == nil)
    }
}

@Suite struct OdometerTests {
    static let t0 = Date(timeIntervalSince1970: 1_790_000_000)
    func at(_ h: Double) -> Date { Self.t0.addingTimeInterval(h * 3600) }
    func inc(_ km: Double) -> FuelAccumulator.Increment { .init(liters: km / 10, km: km) }
    func tank() -> FuelTank { FuelTank(capacityLiters: 50, countingSince: Self.t0.addingTimeInterval(-60)) }
    func near(_ a: Double?, _ b: Double, _ tolerance: Double = 0.0001) -> Bool { a.map { abs($0 - b) < tolerance } ?? false }

    @Test func noReadingNoEstimate() {
        var t = tank()
        t.add(inc(50), at: at(1))
        #expect(t.estimatedOdometerKm == nil)
    }

    @Test func countsFromTheLatestReading() throws {
        var t = tank()
        try t.fill(liters: 30, isFull: true, odometerKm: 1000, at: at(0))
        t.add(inc(40), at: at(1))
        #expect(near(t.estimatedOdometerKm, 1040))
        // A newer reading takes over, and only driving after it adds to it.
        let ok = t.updateOdometer(km: 1050, at: at(2))
        #expect(ok)
        #expect(near(t.estimatedOdometerKm, 1050))
        t.add(inc(10), at: at(3))
        #expect(near(t.estimatedOdometerKm, 1060))
        #expect(near(t.kmSinceOdometerReading, 10))
    }

    @Test func learnsTheDistanceCorrection() throws {
        var t = tank()
        try t.fill(liters: 30, isFull: true, odometerKm: 1000, at: at(0))
        t.add(inc(390), at: at(1))                                    // counted 390 of 400 km
        try t.fill(liters: 30, isFull: true, odometerKm: 1400, at: at(2))
        #expect(near(t.distanceCalibration, 400.0 / 390))
        #expect(t.checkedOdometerLegs == 1)
        t.add(inc(39), at: at(3))
        #expect(near(t.estimatedOdometerKm, 1440))
    }

    @Test func missedDrivesDontSkewTheCorrection() throws {
        var t = tank()
        try t.fill(liters: 30, isFull: true, odometerKm: 1000, at: at(0))
        t.add(inc(300), at: at(1))                                    // a 100 km drive went uncounted
        try t.fill(liters: 30, isFull: true, odometerKm: 1400, at: at(2))
        #expect(t.distanceCalibration == 1 && t.checkedOdometerLegs == 0)
    }

    @Test func tripsFillInDrivesTheAppMissed() throws {
        var t = tank()
        try t.fill(liters: 30, isFull: true, odometerKm: 1000, at: at(0))
        t.add(inc(20), at: at(1))
        t.setRecords(fillUps: t.fillUps, trips: [.init(start: at(5), end: at(5.5), km: 30)], odometer: nil)
        #expect(near(t.estimatedOdometerKm, 1050))
    }

    @Test func neverBelowTheHighestReading() throws {
        var t = tank()
        try t.fill(liters: 30, isFull: true, odometerKm: 1000, at: at(0))
        // Dipstick's odometer, read later, but from an older entry.
        t.setRecords(fillUps: t.fillUps, trips: [], odometer: .init(km: 900, date: at(2)))
        #expect(near(t.estimatedOdometerKm, 1000))
    }

    @Test func dipstickRepeatingAFillUpKeepsItsDate() throws {
        var t = tank()
        try t.fill(liters: 30, isFull: true, odometerKm: 1000, at: at(0))
        t.add(inc(40), at: at(1))
        // Dipstick's odometer is that fill-up's reading, first seen after the drive.
        t.setRecords(fillUps: t.fillUps, trips: [], odometer: .init(km: 1000, date: at(2)))
        #expect(near(t.estimatedOdometerKm, 1040))
    }

    @Test func rejectsReadingsThatDontFit() throws {
        var t = tank()
        try t.fill(liters: 30, isFull: true, odometerKm: 1000, at: at(0))
        let lower = t.updateOdometer(km: 990, at: at(1))
        let typo = t.updateOdometer(km: 100_000, at: at(1))
        #expect(!lower && !typo)
    }
}

@Suite struct RecentFuelTests {
    @Test func sumsTheLastFifteenSeconds() {
        let t0 = Date(timeIntervalSince1970: 1_000_000)
        var recent = RecentFuel()
        #expect(recent.total(now: t0) == nil)
        recent.add(.init(liters: 1), at: t0)
        recent.add(.init(km: 2), at: t0.addingTimeInterval(5))
        recent.add(.init(liters: 0.5), at: t0.addingTimeInterval(10))
        #expect(recent.total(now: t0.addingTimeInterval(10)) == .init(liters: 1.5, km: 2))
        // The first reading has aged out.
        #expect(recent.total(now: t0.addingTimeInterval(20)) == .init(liters: 0.5, km: 2))
        #expect(recent.total(now: t0.addingTimeInterval(40)) == nil)
        recent.add(.init(liters: 0.1), at: t0.addingTimeInterval(41))
        recent.reset()
        #expect(recent.total(now: t0.addingTimeInterval(41)) == nil)
    }
}
