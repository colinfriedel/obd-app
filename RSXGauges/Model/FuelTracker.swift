import Combine
import Foundation
import OBDKit
import UIKit

/// Keeps the fuel estimate: counts fuel and distance from live readings of your own car,
/// asks for the readings that needs in the background, and saves the tank on the phone.
/// Fill-ups, trips and the odometer come from Dipstick when it's on this phone; without it
/// (the iPhone 8) fill-ups are logged here.
@MainActor
final class FuelTracker: ObservableObject {
    @Published private(set) var tank: FuelTank
    /// Uncalibrated flow right now times the calibration; nil when not counting.
    @Published private(set) var litersPerHour: Double?
    /// Fuel (calibrated) and distance over the last 15 s, for live mpg; nil when not counting.
    @Published private(set) var recentFuel: FuelAccumulator.Increment?
    /// Fuel (calibrated) and distance counted since the trip was reset (Drive's trip).
    @Published private(set) var tripFuel = FuelAccumulator.Increment()

    /// The Dipstick car in use, and all of them to choose from; none without Dipstick.
    @Published private(set) var dipstickCar: DipstickFuelLog.Car?
    @Published private(set) var dipstickCars: [DipstickFuelLog.Car] = []

    private let store: GaugeStore
    private let url: URL
    private let defaults: UserDefaults
    private let dipstickURL: URL?
    private var dipstickModified: Date?
    private var lastDipstickCheck = Date.distantPast
    private static let dipstickCarKey = "dipstickCar"
    private var accumulator = FuelAccumulator()
    private var pending = FuelAccumulator.Increment()
    private var recent = RecentFuel()
    /// Uncalibrated, like `pending`.
    private var trip = FuelAccumulator.Increment()
    private var lastReading = Date.distantPast
    private var lastSave = Date.distantPast
    private var unsaved = false
    private var subscriptions: Set<AnyCancellable> = []

    static let pids: Set<UInt8> = [0x0B, 0x0C, 0x0D, 0x0F, 0x34]
    /// Polled whatever screen is up once there's a tank to track. Modest rates: the K-line
    /// manages about five requests a second in all.
    static let requests = [
        PollRequest(key: .pid(0x0B), rate: 0.6), PollRequest(key: .pid(0x0C), rate: 0.5),
        PollRequest(key: .pid(0x0D), rate: 0.4), PollRequest(key: .pid(0x34), rate: 0.4),
        PollRequest(key: .pid(0x0F), rate: 0.03),
    ]

    /// 13.2 US gallons, the RSX's tank; editable on the Fuel screen.
    static let defaultCapacityLiters = 49.97

    init(store: GaugeStore, defaults: UserDefaults = .standard) {
        self.store = store
        self.defaults = defaults
        dipstickURL = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: DipstickFuelLog.appGroup)?
            .appendingPathComponent(DipstickFuelLog.fileName)
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        url = dir.appendingPathComponent("fuel-tank.json")
        tank = FuelTank(capacityLiters: Self.defaultCapacityLiters)
        if let data = try? Data(contentsOf: url) {
            if let saved = try? JSONDecoder().decode(FuelTank.self, from: data) {
                tank = saved
            } else {
                // Keep an unreadable file instead of writing over the fill-up history.
                try? data.write(to: url.appendingPathExtension("unreadable"))
            }
        }
        unsaved = true   // keeps the day counting began, even before the first drive
        save()
        readDipstick()
        store.onReading = { [weak self] in self?.handle($0) }
        NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)
            .sink { [weak self] _ in self?.readDipstick() }
            .store(in: &subscriptions)
        Timer.publish(every: 2, on: .main, in: .common).autoconnect()
            .sink { [weak self] in self?.tick($0) }
            .store(in: &subscriptions)
        // Same trip as Drive's trip distance and stats.
        store.$tripStarted
            .sink { [weak self] _ in self?.trip = .init(); self?.publishEconomy(Date()) }
            .store(in: &subscriptions)
        for name in [UIApplication.didEnterBackgroundNotification, UIApplication.willTerminateNotification] {
            NotificationCenter.default.publisher(for: name)
                .sink { [weak self] _ in self?.flush(); self?.save() }
                .store(in: &subscriptions)
        }
    }

    /// Only your own car counts, never demo data or a guest.
    private var counts: Bool {
        tank.isTracking && !store.isSimulated && store.currentCar != nil && !store.isGuestCar
    }

    private func handle(_ reading: Reading) {
        guard Self.pids.contains(reading.pid), let value = reading.value.primary else { return }
        guard counts else { accumulator.reset(); recent.reset(); return }
        let i = accumulator.add(pid: reading.pid, value: value, at: reading.timestamp)
        pending.liters += i.liters
        pending.km += i.km
        trip.liters += i.liters
        trip.km += i.km
        recent.add(i, at: reading.timestamp)
        lastReading = reading.timestamp
    }

    private func tick(_ now: Date) {
        if now.timeIntervalSince(lastDipstickCheck) > 10 { readDipstick() }
        store.setBackgroundRequests(counts ? Self.requests : [], for: "fuel")
        flush()
        let flow = counts && now.timeIntervalSince(lastReading) < FuelAccumulator.maxGap
            ? accumulator.litersPerHour.map { $0 * tank.calibration } : nil
        if flow != litersPerHour { litersPerHour = flow }
        publishEconomy(now)
        if unsaved, now.timeIntervalSince(lastSave) > 15 { save() }
    }

    private func publishEconomy(_ now: Date) {
        let c = tank.calibration
        let live = counts ? recent.total(now: now).map { FuelAccumulator.Increment(liters: $0.liters * c, km: $0.km) } : nil
        if live != recentFuel { recentFuel = live }
        let tripNow = FuelAccumulator.Increment(liters: trip.liters * c, km: trip.km)
        if tripNow != tripFuel { tripFuel = tripNow }
    }

    /// Counts what's pending and writes the tank now (the app may be suspended next).
    func saveNow() {
        flush()
        save()
    }

    private func flush() {
        guard !pending.isZero else { return }
        tank.add(pending, at: lastReading)
        pending = .init()
        unsaved = true
    }

    private func save() {
        guard unsaved, let data = try? JSONEncoder().encode(tank) else { return }
        do {
            // Readable while the phone is locked: drives are counted in the background.
            try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            unsaved = false
            lastSave = Date()
        } catch {}   // still unsaved, tried again on the next tick
    }

    // MARK: Dipstick

    /// Takes in Dipstick's fuel log if it changed. Never writes to it.
    private func readDipstick(force: Bool = false) {
        lastDipstickCheck = Date()
        guard let dipstickURL,
              let modified = try? FileManager.default.attributesOfItem(atPath: dipstickURL.path)[.modificationDate] as? Date else {
            if dipstickCar != nil { dipstickCar = nil; dipstickCars = [] }
            dipstickModified = nil
            return
        }
        guard force || modified != dipstickModified,
              let data = try? Data(contentsOf: dipstickURL),
              let log = try? DipstickFuelLog(data: data) else { return }
        dipstickModified = modified
        dipstickCars = log.cars
        dipstickCar = log.car(preferring: defaults.string(forKey: Self.dipstickCarKey))
        if let car = dipstickCar { edit { $0.setRecords(from: car, exportedAt: log.exportedAt) } }
    }

    func chooseDipstickCar(_ car: DipstickFuelLog.Car) {
        defaults.set(car.id, forKey: Self.dipstickCarKey)
        readDipstick(force: true)
    }

    // MARK: Changes from the Fuel screen

    private func edit(_ change: (inout FuelTank) throws -> Void) rethrows {
        flush()
        try change(&tank)
        unsaved = true
        save()
    }

    func fill(liters: Double, isFull: Bool, odometerKm: Double?) throws {
        try edit { try $0.fill(liters: liters, isFull: isFull, odometerKm: odometerKm) }
    }

    func updateOdometer(km: Double) -> Bool {
        var ok = false
        edit { ok = $0.updateOdometer(km: km) }
        return ok
    }

    func undoLastFill() { edit { $0.undoLastFill() } }
    func setCapacity(liters: Double) { edit { $0.capacityLiters = liters } }
}
