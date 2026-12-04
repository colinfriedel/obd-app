import Combine
import DipstickDesign
import Foundation
import OBDKit

/// Runs the OBDKit connection and publishes what the screens show: connection state,
/// latest values, 60 s history, trip min/max/average, polling rates, and diagnostics.
@MainActor
final class GaugeStore: ObservableObject {
    struct Sample: Equatable {
        let value: PIDValue
        let time: Date
        var number: Double? { value.primary }
    }

    /// Trip statistics in native units since the trip started.
    struct TripStats: Equatable {
        var min: Double
        var max: Double
        var sum: Double
        var count: Int
        var average: Double { count > 0 ? sum / Double(count) : 0 }

        init(_ v: Double) { min = v; max = v; sum = v; count = 1 }

        mutating func add(_ v: Double) {
            min = Swift.min(min, v)
            max = Swift.max(max, v)
            sum += v
            count += 1
        }
    }

    @Published private(set) var state: ConnectionState = .idle
    @Published private(set) var adapter: AdapterInfo?
    @Published private(set) var supported: Set<UInt8> = []
    @Published private(set) var latest: [GaugeItem: Sample] = [:]
    @Published private(set) var history: [GaugeItem: [SparkPoint]] = [:]
    @Published private(set) var trip: [GaugeItem: TripStats] = [:]
    @Published private(set) var tripDistanceKm: Double = 0
    @Published private(set) var tripStarted = Date()
    @Published private(set) var rates: [GaugeItem: Double] = [:]
    @Published private(set) var budget: PollBudget?
    @Published private(set) var droppedItems: Set<GaugeItem> = []
    /// Ticks twice a second so staleness updates even when no data arrives.
    @Published private(set) var now = Date()
    @Published private(set) var isSimulated = false

    // MARK: Guest car
    /// The connected car's fingerprint, once it has said which readings it supports.
    @Published private(set) var currentCar: CarFingerprint?
    /// "Your car". Starts as the RSX; "This is my car" in Settings replaces it.
    @Published private(set) var homeCar: CarFingerprint
    /// Turned on by hand for this connection (Settings), e.g. a car that fingerprints like yours.
    @Published var guestByHand = false { didSet { if guestByHand != oldValue { noteGuestChange() } } }
    /// Log files recorded on a guest car, labeled in Log export.
    @Published private(set) var guestLogNames: Set<String>
    private let defaults: UserDefaults
    private static let homeCarKey = "homeCar"
    private static let guestLogsKey = "guestLogs"

    static let historyWindow: TimeInterval = 60
    /// Minimum age before a value counts as stale (spec: ~3 s).
    static let minimumStaleAge: TimeInterval = 3

    private var manager: ConnectionManager?
    private var logger: RawLogger?
    private var eventsTask: Task<Void, Never>?
    private var ticker: AnyCancellable?
    private var demand: [String: [GaugeItem]] = [:]
    /// Polled whatever screen is showing, by who needs them (alerts, the fuel estimate).
    private var backgroundRequests: [String: [PollRequest]] = [:]
    /// Every decoded reading, as it arrives.
    var onReading: ((Reading) -> Void)?
    private var lastSpeedSample: (kmh: Double, time: Date)?
    private var readingsLog: [Reading] = []
    private var batteryLog: [(date: Date, volts: Double)] = []
    private static let readingsLogLimit = 50_000

    let logDirectory: URL = {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return docs.appendingPathComponent("Logs", isDirectory: true)
    }()

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        homeCar = defaults.data(forKey: Self.homeCarKey).flatMap { try? JSONDecoder().decode(CarFingerprint.self, from: $0) }
            ?? .rsx2003
        guestLogNames = Set(defaults.stringArray(forKey: Self.guestLogsKey) ?? [])
        ticker = Timer.publish(every: 0.5, on: .main, in: .common).autoconnect()
            .sink { [weak self] date in self?.now = date }
    }

    // MARK: Connection

    /// Starts a session: the simulated RSX in demo mode, otherwise the paired OBDLink CX over Bluetooth.
    func start(demo: Bool, adapterID: UUID?, adapterName: String?) {
        stop()
        let transport: any OBDTransport
        if demo {
            transport = MockTransport.demo(startWarm: false)
        } else if let adapterID {
            transport = BLETransport(peripheralID: adapterID, displayName: adapterName ?? "OBDLink CX")
        } else {
            isSimulated = false
            state = .disconnected(reason: "No adapter paired. Pair your OBDLink CX in More › Settings › Adapter, or turn on Demo mode.")
            return
        }
        isSimulated = transport.isSimulated
        let logger = RawLogger.session(in: logDirectory)
        self.logger = logger
        let manager = ConnectionManager(transport: transport, logger: logger)
        self.manager = manager
        resetTrip()
        readingsLog = []   // the CSV covers this session only, never demo data mixed with the car
        batteryLog = []
        eventsTask = Task { [weak self] in
            for await event in manager.events {
                self?.handle(event)
            }
        }
        Task {
            await manager.setPollRequests(currentRequests())
            await manager.start()
        }
    }

    /// A session is running (connecting, live or retrying), not stopped.
    var isRunning: Bool { manager != nil }

    func stop() {
        eventsTask?.cancel()
        eventsTask = nil
        if let manager {
            Task { await manager.stop() }
        }
        if let logger {
            Task { await logger.close() }
        }
        manager = nil
        logger = nil   // first, so clearing the guest state below doesn't relabel the log
        currentCar = nil
        guestByHand = false
        state = .idle
        adapter = nil
        supported = []
        latest = [:]
        history = [:]
        rates = [:]
        budget = nil
        droppedItems = []
    }

    private func handle(_ event: OBDEvent) {
        switch event {
        case .state(let s):
            state = s
            if case .connected(let proto) = s, !supported.isEmpty {
                let car = CarFingerprint(protocolName: proto, supportedPIDs: supported)
                if car != currentCar {
                    currentCar = car
                    noteGuestChange()
                }
            }
        case .adapter(let info):
            adapter = info
        case .supportedPIDs(let set):
            supported = set
        case .reading(let reading):
            record(.pid(reading.pid), value: reading.value, at: reading.timestamp)
            onReading?(reading)
            readingsLog.append(reading)
            if readingsLog.count > Self.readingsLogLimit { readingsLog.removeFirst(readingsLog.count - Self.readingsLogLimit) }
        case .batteryVoltage(let v, let date):
            record(.battery, value: .number(v), at: date)
            batteryLog.append((date, v))
            if batteryLog.count > Self.readingsLogLimit { batteryLog.removeFirst(batteryLog.count - Self.readingsLogLimit) }
        case .pidDropped(let pid):
            droppedItems.insert(.pid(pid))
        case .pollStats(let r, let b):
            var mapped: [GaugeItem: Double] = [:]
            for (key, rate) in r {
                switch key {
                case .pid(let p): mapped[.pid(p)] = rate
                case .batteryVoltage: mapped[.battery] = rate
                }
            }
            rates = mapped
            budget = b
        }
    }

    private func record(_ item: GaugeItem, value: PIDValue, at time: Date) {
        latest[item] = Sample(value: value, time: time)
        guard let n = value.primary else { return }
        var points = history[item, default: []]
        points.append(SparkPoint(time: time, value: n))
        if let first = points.first, time.timeIntervalSince(first.time) > Self.historyWindow + 5 {
            points.removeAll { time.timeIntervalSince($0.time) > Self.historyWindow }
        }
        history[item] = points
        if trip[item] == nil { trip[item] = TripStats(n) } else { trip[item]!.add(n) }

        if item == .speed {
            if let last = lastSpeedSample {
                let dt = min(time.timeIntervalSince(last.time), 5)
                if dt > 0 { tripDistanceKm += (last.kmh + n) / 2 * dt / 3600 }
            }
            lastSpeedSample = (n, time)
        }
    }

    /// Drive's mixture reading: the upstream air-fuel sensor (PID 34) when the car reports it,
    /// as the RSX does, otherwise the downstream O2 sensor.
    var mixtureItem: GaugeItem {
        supported.contains(0x34) ? .airFuelUpstream : .o2Downstream
    }

    func resetTrip() {
        trip = [:]
        tripDistanceKm = 0
        tripStarted = Date()
        lastSpeedSample = nil
    }

    // MARK: Guest car

    /// A car other than yours: the Threshold Helper doesn't learn from it and its logs are
    /// labeled. Demo data is never a guest (it simulates the RSX).
    var isGuestCar: Bool {
        guard !isSimulated else { return false }
        if guestByHand { return true }
        guard let currentCar else { return false }
        return !homeCar.matches(currentCar)
    }

    /// Makes the connected car "your car" from now on.
    func setCurrentCarAsHome() {
        guard let currentCar else { return }
        homeCar = currentCar
        guestByHand = false
        if let data = try? JSONEncoder().encode(currentCar) { defaults.set(data, forKey: Self.homeCarKey) }
        noteGuestChange()
    }

    private func noteGuestChange() {
        guard let logger, let name = logger.fileURL?.lastPathComponent else { return }
        let guest = isGuestCar
        if guest { guestLogNames.insert(name) } else { guestLogNames.remove(name) }
        defaults.set(Array(guestLogNames), forKey: Self.guestLogsKey)
        let text = guest
            ? "guest car: \(currentCar?.summary ?? "?")\(guestByHand ? " (set by hand)" : "") · your car: \(homeCar.summary)"
            : "your car: \(currentCar?.summary ?? homeCar.summary)"
        Task { await logger.note(text) }
    }

    // MARK: Polling demand

    /// Each visible screen says what it shows; the poller requests the union.
    /// Battery voltage is always included (it costs no K-line time).
    func setDemand(_ items: [GaugeItem], for screen: String) {
        demand[screen] = items
        pushRequests()
    }

    func clearDemand(for screen: String) {
        demand[screen] = nil
        pushRequests()
    }

    private func currentRequests() -> [PollRequest] {
        var seen = Set<GaugeItem>()
        var items: [GaugeItem] = []
        // Drive covers the whole screen, so while it's up the tab underneath gets no bus time.
        let screens = demand["drive"].map { [$0] } ?? demand.keys.sorted().compactMap { demand[$0] }
        for screenItems in screens {
            for item in screenItems where seen.insert(item).inserted { items.append(item) }
        }
        if seen.insert(.battery).inserted { items.append(.battery) }
        // One request per key, at the fastest rate anyone asked for.
        var requests = items.map(\.pollRequest)
        for extra in backgroundRequests.keys.sorted().flatMap({ backgroundRequests[$0] ?? [] }) {
            if let i = requests.firstIndex(where: { $0.key == extra.key }) {
                if extra.rate > requests[i].rate { requests[i] = extra }
            } else {
                requests.append(extra)
            }
        }
        return requests
    }

    func setBackgroundRequests(_ requests: [PollRequest], for source: String) {
        guard requests != backgroundRequests[source, default: []] else { return }
        backgroundRequests[source] = requests
        pushRequests()
    }

    private func pushRequests() {
        guard let manager else { return }
        let requests = currentRequests()
        Task { await manager.setPollRequests(requests) }
    }

    /// Whether adding these items to the current demand would exceed the polling budget.
    func wouldExceedBudget(with items: [GaugeItem]) -> Bool {
        let busRate = Set(items).filter { $0 != .battery }.map(\.nominalRate).reduce(0, +)
        return busRate > (budget?.capacity ?? PollScheduler.defaultCapacity)
    }

    // MARK: Reading values

    var isLive: Bool {
        switch state {
        case .connected, .stale: true
        default: false
        }
    }

    func sample(_ item: GaugeItem) -> Sample? { latest[item] }

    func number(_ item: GaugeItem) -> Double? { latest[item]?.number }

    /// Stale after ~3 s without an update, or longer for slow items: each item's
    /// threshold is 3x its expected update interval given the current bus share.
    func isStale(_ item: GaugeItem) -> Bool {
        guard let sample = latest[item] else { return false }
        guard isLive else { return true }
        let share = budget.map { $0.requested > 0 ? min(1, $0.capacity / $0.requested) : 1 } ?? 1
        let expectedRate = item == .battery ? item.nominalRate : item.nominalRate * share
        let threshold = max(Self.minimumStaleAge, 3 / max(expectedRate, 0.01))
        return now.timeIntervalSince(sample.time) > threshold
    }

    func points(_ item: GaugeItem) -> [SparkPoint] { history[item] ?? [] }

    func isSupported(_ item: GaugeItem) -> Bool {
        switch item {
        case .battery: true
        case .pid(let p): supported.isEmpty || supported.contains(p)
        }
    }

    // MARK: Diagnostics

    func readDiagnostics() async throws -> DiagnosticsSnapshot {
        guard let manager else { throw ELMError.unableToConnect }
        return try await manager.readDiagnostics()
    }

    func runConnectionReport() async throws -> ConnectionReport {
        guard let manager else { throw ELMError.unableToConnect }
        let report = try await manager.runConnectionReport()
        await logger?.note("connection report:\n" + report.textSummary())
        await logger?.flush()
        return report
    }

    func clearCodes(_ confirmation: ClearCodesConfirmation) async throws {
        guard let manager else { throw ELMError.unableToConnect }
        try await manager.clearCodes(confirmation)
    }

    // MARK: Export

    /// The current session's raw command/response log, if any.
    var rawLogURL: URL? { logger?.fileURL }

    func flushLog() async { await logger?.flush() }

    /// Writes readings from this session to a CSV file and returns its URL.
    func exportCSV(units: UnitPreferences) throws -> URL {
        let name = isGuestCar ? "guest-car-readings.csv" : "rsx-readings.csv"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        try ReadingCSV.csv(for: readingsLog, battery: batteryLog, prefs: units).write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    var readingsCount: Int { readingsLog.count + batteryLog.count }

    /// Every session's raw log plus a CSV decoded from each, zipped (Log export › Share all logs).
    func exportAllLogs(units: UnitPreferences) async throws -> URL {
        await logger?.flush()
        let directory = logDirectory, guests = guestLogNames, current = logger?.fileURL?.lastPathComponent
        return try await Task.detached(priority: .userInitiated) {
            try LogBundle.make(from: directory, guests: guests, current: current, units: units)
        }.value
    }
}
