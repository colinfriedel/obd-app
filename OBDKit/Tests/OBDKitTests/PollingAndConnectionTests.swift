import Foundation
import Testing
@testable import OBDKit

@Suite struct PollSchedulerTests {
    /// Runs the scheduler against a fake bus where every request takes `latency` seconds.
    func simulate(_ scheduler: inout PollScheduler, seconds: Double, latency: Double) -> [PollKey: Int] {
        var counts: [PollKey: Int] = [:]
        var now = 0.0
        while now < seconds {
            guard let key = scheduler.next(now: now) else { now += 0.01; continue }
            let cost = key.usesBus ? latency : 0.02
            now += cost
            scheduler.record(key, at: now, latency: cost, success: true)
            counts[key, default: 0] += 1
        }
        return counts
    }

    @Test func fastItemsGetMoreUpdatesThanSlow() {
        var s = PollScheduler()
        s.setRequests([
            PollRequest(key: .pid(0x06), rate: 1.5),
            PollRequest(key: .pid(0x14), rate: 1.5),
            PollRequest(key: .pid(0x05), rate: 0.2),
        ])
        let counts = simulate(&s, seconds: 60, latency: 0.14)
        let fast = counts[.pid(0x06)]!, slow = counts[.pid(0x05)]!
        #expect(Double(fast) / Double(slow) > 6)
        #expect(Double(fast) / Double(slow) < 9)
        #expect(abs(counts[.pid(0x06)]! - counts[.pid(0x14)]!) <= 1)
    }

    @Test func busNeverIdlesAndRespectsCapacity() {
        var s = PollScheduler()
        s.setRequests([PollRequest(key: .pid(0x05), rate: 0.2)])
        let counts = simulate(&s, seconds: 10, latency: 0.14)
        // One slow item still uses the whole bus (~7 req/s).
        #expect(counts[.pid(0x05)]! > 60)
    }

    @Test func batteryRunsOnItsOwnTimer() {
        var s = PollScheduler()
        s.setRequests([PollRequest(key: .pid(0x06), rate: 1.5), .battery(every: 2)])
        let counts = simulate(&s, seconds: 20, latency: 0.14)
        #expect((9...11).contains(counts[.batteryVoltage]!))
    }

    @Test func onlyBatteryWaitsUntilDue() {
        var s = PollScheduler()
        s.setRequests([.battery(every: 2)])
        #expect(s.next(now: 0) == .batteryVoltage)
        s.record(.batteryVoltage, at: 0, latency: 0.02, success: true)
        #expect(s.next(now: 1) == nil)
        #expect(abs(s.delayUntilNextDue(now: 1)! - 1) < 1e-9)
        #expect(s.next(now: 2) == .batteryVoltage)
    }

    @Test func capacityLearnsFromLatency() {
        var s = PollScheduler()
        s.setRequests([PollRequest(key: .pid(0x06), rate: 1.5)])
        _ = simulate(&s, seconds: 30, latency: 0.2)
        #expect(abs(s.capacity - 5) < 0.2)
    }

    @Test func budgetMeter() {
        var s = PollScheduler()
        s.setRequests([
            PollRequest(key: .pid(0x06), rate: 1.5), PollRequest(key: .pid(0x07), rate: 1.5),
            PollRequest(key: .pid(0x14), rate: 1.5), PollRequest(key: .pid(0x11), rate: 1.5),
            PollRequest(key: .pid(0x05), rate: 0.2), PollRequest(key: .pid(0x0F), rate: 0.2),
            .battery(),
        ])
        #expect(abs(s.budget.requested - 6.4) < 1e-9)   // battery doesn't count
        #expect(!s.budget.isOverBudget)
        #expect(s.wouldExceedBudget(adding: PollRequest(key: .pid(0x0C), rate: 1.5)))
        #expect(!s.wouldExceedBudget(adding: PollRequest(key: .pid(0x0C), rate: 0.5)))
        #expect(!s.wouldExceedBudget(adding: .battery()))
    }

    @Test func measuredRate() {
        var s = PollScheduler()
        s.setRequests([PollRequest(key: .pid(0x06), rate: 1.5), PollRequest(key: .pid(0x05), rate: 0.5)])
        _ = simulate(&s, seconds: 20, latency: 0.125)   // 8 req/s total
        #expect(abs(s.measuredRate(for: .pid(0x06), now: 20) - 6) < 0.5)
        #expect(abs(s.measuredRate(for: .pid(0x05), now: 20) - 2) < 0.5)
    }

    @Test func settingRequestsKeepsHistory() {
        var s = PollScheduler()
        s.setRequests([PollRequest(key: .pid(0x06), rate: 1.5)])
        s.record(.pid(0x06), at: 1, latency: 0.1, success: true)
        s.setRequests([PollRequest(key: .pid(0x06), rate: 1.5), PollRequest(key: .pid(0x05), rate: 0.2)])
        #expect(s.next(now: 1.1) == .pid(0x05))   // never polled beats recently polled
    }
}

@Suite(.serialized) struct ConnectionManagerTests {
    func fastConfig() -> ConnectionManager.Configuration {
        var c = ConnectionManager.Configuration()
        c.ecuRetryInterval = .milliseconds(50)
        c.maxReconnectDelay = .milliseconds(100)
        c.timeouts.command = .milliseconds(300)
        c.timeouts.busInit = .milliseconds(500)
        return c
    }

    /// Collects events until `predicate` is satisfied or the timeout passes.
    func waitFor(_ manager: ConnectionManager, timeout: Duration = .seconds(5),
                 _ predicate: @escaping @Sendable ([OBDEvent]) -> Bool) async -> [OBDEvent] {
        let collector = Task {
            var seen: [OBDEvent] = []
            for await e in manager.events {
                seen.append(e)
                if predicate(seen) { break }
            }
            return seen
        }
        let timer = Task { try? await Task.sleep(for: timeout); collector.cancel() }
        let result = await collector.value
        timer.cancel()
        return result
    }

    static func states(_ events: [OBDEvent]) -> [ConnectionState] {
        events.compactMap { if case .state(let s) = $0 { return s } else { return nil } }
    }

    static func readings(_ events: [OBDEvent]) -> [Reading] {
        events.compactMap { if case .reading(let r) = $0 { return r } else { return nil } }
    }

    @Test func demoConnectsDiscoversAndPolls() async throws {
        let manager = ConnectionManager(transport: MockTransport(responder: SimulatedRSX(startWarm: true)), configuration: fastConfig())
        await manager.setPollRequests([
            PollRequest(pid: PIDRegistry.definition(for: 0x05)!),
            PollRequest(pid: PIDRegistry.definition(for: 0x06)!),
            PollRequest(key: .pid(0x42), rate: 1.5),   // not supported by the car: must be skipped
            .battery(),
        ])
        await manager.start()
        let events = await waitFor(manager) { e in
            Set(Self.readings(e).map(\.pid)).isSuperset(of: [0x05, 0x06])
        }
        await manager.stop()

        let states = Self.states(events)
        #expect(states.contains(.searching))
        #expect(states.contains(.connected(protocolName: "ISO 14230")))
        #expect(await manager.supportedPIDs == SimulatedRSX.supportedMode01)
        #expect(await manager.adapterInfo?.isSTN == true)
        #expect(await manager.verifiedVoltage != nil)
        #expect(!Self.readings(events).contains { $0.pid == 0x42 })
        let coolant = try #require(Self.readings(events).first { $0.pid == 0x05 })
        #expect((80...95).contains(coolant.value.primary!))
    }

    @Test func readsAndClearsCodes() async throws {
        let manager = ConnectionManager(transport: MockTransport(responder: SimulatedRSX(startWarm: true)), configuration: fastConfig())
        await manager.start()
        _ = await waitFor(manager) { Self.states($0).contains { $0.isLive } }

        let before = try await manager.readDiagnostics()
        #expect(before.stored.map(\.code) == ["P0420"])
        #expect(before.pending.map(\.code) == ["P0141"])
        #expect(before.monitorStatus?.milOn == true)
        #expect(before.freezeFrame?.triggerCode?.code == "P0420")
        #expect(before.freezeFrame?.readings.contains { $0.pid == 0x05 } == true)

        try await manager.clearCodes(ClearCodesConfirmation())
        let after = try await manager.readDiagnostics()
        #expect(after.stored.isEmpty)
        #expect(after.pending.isEmpty)
        #expect(after.monitorStatus?.milOn == false)
        #expect(after.monitorStatus?.incompleteMonitors.count == 4)
        #expect(after.freezeFrame == nil)
        await manager.stop()
    }

    @Test func ignitionOffWaitsForECU() async {
        let responder = ScriptedResponder(["0100": "SEARCHING...\rUNABLE TO CONNECT"])
        let manager = ConnectionManager(transport: MockTransport(responder: responder), configuration: fastConfig())
        await manager.start()
        let events = await waitFor(manager) { Self.states($0).contains(.waitingForECU) }
        await manager.stop()
        #expect(Self.states(events).contains(.waitingForECU))
        #expect(!Self.states(events).contains { $0.isLive })
    }

    @Test func ignitionComesOnLater() async {
        // First two attempts fail (ignition off), then the car answers.
        let responder = ScriptedResponder(["0100": ["UNABLE TO CONNECT", "UNABLE TO CONNECT", "41 00 80 00 00 00"]])
        let manager = ConnectionManager(transport: MockTransport(responder: responder), configuration: fastConfig())
        await manager.start()
        let events = await waitFor(manager) { Self.states($0).contains { $0.isLive } }
        await manager.stop()
        let states = Self.states(events)
        #expect(states.contains(.waitingForECU))
        #expect(states.last?.isLive == true)
        #expect(await manager.supportedPIDs == [0x01])
    }

    @Test func reconnectsAfterAdapterDrops() async {
        var options = MockTransport.Options()
        options.disconnectAfterCommands = 25
        let transport = MockTransport(responder: SimulatedRSX(startWarm: true), options: options)
        let manager = ConnectionManager(transport: transport, configuration: fastConfig())
        await manager.setPollRequests([PollRequest(key: .pid(0x05), rate: 1)])
        await manager.start()
        let events = await waitFor(manager) { e in
            Self.states(e).filter { $0.isLive }.count >= 2
        }
        await manager.stop()
        let states = Self.states(events)
        #expect(states.contains { if case .disconnected = $0 { return true } else { return false } })
        #expect(states.filter { $0.isLive }.count >= 2)
    }

    @Test func goesStaleWhenDataStops() async {
        var config = fastConfig()
        config.staleAfter = 0.3
        config.noDataDropThreshold = .max
        // Supported, but every live request returns NO DATA.
        let responder = ScriptedResponder(["0100": "41 00 08 00 00 00", "0105": "NO DATA"])
        var options = MockTransport.Options()
        options.latency = .milliseconds(10)
        let manager = ConnectionManager(transport: MockTransport(responder: responder, options: options), configuration: config)
        await manager.setPollRequests([PollRequest(key: .pid(0x05), rate: 1)])
        await manager.start()
        let events = await waitFor(manager) { e in
            Self.states(e).contains { if case .stale = $0 { return true } else { return false } }
        }
        await manager.stop()
        #expect(Self.states(events).contains(.stale(protocolName: "ISO 14230")))
    }

    @Test func dropsPIDAfterRepeatedNoData() async {
        let responder = ScriptedResponder(["0100": "41 00 08 00 00 00", "0105": "NO DATA"])
        let manager = ConnectionManager(transport: MockTransport(responder: responder), configuration: fastConfig())
        await manager.setPollRequests([PollRequest(key: .pid(0x05), rate: 1)])
        await manager.start()
        let events = await waitFor(manager) { e in
            e.contains { if case .pidDropped(0x05) = $0 { return true } else { return false } }
        }
        await manager.stop()
        #expect(events.contains { if case .pidDropped(0x05) = $0 { return true } else { return false } })
    }

    @Test func answeredPIDIsNeverDropped() async {
        // Coolant answers once, then only NO DATA: a hiccup, not an unsupported PID.
        let responder = ScriptedResponder(["0100": ["41 00 08 00 00 00"], "0105": ["41 05 7B", "NO DATA"]])
        let manager = ConnectionManager(transport: MockTransport(responder: responder), configuration: fastConfig())
        await manager.setPollRequests([PollRequest(key: .pid(0x05), rate: 20)])
        await manager.start()
        let events = await waitFor(manager, timeout: .seconds(1.5)) { e in
            e.contains { if case .pidDropped = $0 { return true } else { return false } }
        }
        await manager.stop()
        #expect(Self.readings(events).contains { $0.pid == 0x05 })
        #expect(!events.contains { if case .pidDropped = $0 { return true } else { return false } })
    }

    /// Like the RSX's ECU: ignores (NO DATA) a request that arrives within 55 ms of its last reply.
    struct StrictKLine: MockResponder {
        var minimumGap: TimeInterval = 0.055
        var lastBusReply: TimeInterval = -1
        mutating func reply(to command: MockCommand, elapsed: TimeInterval) -> String {
            guard !command.isAT, !command.normalized.hasPrefix("ST") else {
                return ScriptedResponder.defaultReply(command)
            }
            // An ignored request gets no reply (the adapter times out), so the bus stays quiet.
            if lastBusReply >= 0, elapsed - lastBusReply < minimumGap { return "NO DATA" }
            lastBusReply = elapsed
            switch command.normalized {
            case "0100": return "41 00 08 04 00 00"   // 05 and 0D
            case "0105": return "41 05 7B"
            case "010D": return "41 0D 30"
            default: return "NO DATA"
            }
        }
    }

    func noDataCount(gap: Duration) async -> (noData: Int, readings: Int) {
        var config = fastConfig()
        config.timeouts.busRequestGap = gap
        let logger = RawLogger(fileURL: nil, recentLimit: 10_000)
        let manager = ConnectionManager(transport: MockTransport(responder: StrictKLine()), logger: logger,
                                        configuration: config)
        await manager.setPollRequests([PollRequest(key: .pid(0x05), rate: 20), PollRequest(key: .pid(0x0D), rate: 20)])
        await manager.start()
        let events = await waitFor(manager, timeout: .seconds(1.2)) { _ in false }
        await manager.stop()
        let noData = await logger.recentEntries.filter { $0.direction == .received && $0.text.contains("NO DATA") }.count
        return (noData, Self.readings(events).count)
    }

    @Test func busGapWidensAfterMissedReplies() async {
        // An ECU that needs 75 ms: the default 60 ms gap misses, then widens to 80 ms and stays clean.
        var config = fastConfig()
        config.timeouts.busRequestGap = .milliseconds(60)
        let logger = RawLogger(fileURL: nil, recentLimit: 10_000)
        let manager = ConnectionManager(transport: MockTransport(responder: StrictKLine(minimumGap: 0.075)),
                                        logger: logger, configuration: config)
        await manager.setPollRequests([PollRequest(key: .pid(0x05), rate: 20), PollRequest(key: .pid(0x0D), rate: 20)])
        await manager.start()
        let events = await waitFor(manager, timeout: .seconds(2.5)) { _ in false }
        await manager.stop()
        #expect(await manager.busRequestGap == .milliseconds(80))
        let replies = await logger.recentEntries.filter { $0.direction == .received }
        #expect(!replies.suffix(15).contains { $0.text.contains("NO DATA") })
        #expect(!events.contains { if case .pidDropped = $0 { return true } else { return false } })
    }

    /// Answers normally, then goes silent like the RSX at engine-off (NO DATA to everything).
    struct SwitchedOffCar: MockResponder {
        mutating func reply(to command: MockCommand, elapsed: TimeInterval) -> String {
            if command.isAT { return ScriptedResponder.defaultReply(command) }
            if elapsed > 1 { return "NO DATA" }
            switch command.normalized {
            case "0100": return "41 00 08 04 00 00"
            case "0105": return "41 05 7B"
            case "010D": return "41 0D 30"
            default: return "NO DATA"
            }
        }
    }

    @Test func busGapRecoversAfterEngineOff() async {
        var config = fastConfig()
        config.timeouts.busRequestGap = .milliseconds(60)
        let logger = RawLogger(fileURL: nil, recentLimit: 10_000)
        let manager = ConnectionManager(transport: MockTransport(responder: SwitchedOffCar()), logger: logger,
                                        configuration: config)
        await manager.setPollRequests([PollRequest(key: .pid(0x05), rate: 20), PollRequest(key: .pid(0x0D), rate: 20)])
        await manager.start()
        _ = await waitFor(manager, timeout: .seconds(8)) { _ in false }
        let notes = await logger.recentEntries.map(\.text)
        #expect(notes.contains { $0.contains("bus gap widened") })
        #expect(notes.contains { $0.contains("bus gap back to 60 ms") })
        #expect(await manager.busRequestGap == .milliseconds(60))
        await manager.stop()
    }

    @Test func busGapStopsKLineNoData() async {
        let without = await noDataCount(gap: .zero)
        #expect(without.noData > 3)   // the bug seen on the car: every other request ignored
        let with = await noDataCount(gap: .milliseconds(100))
        #expect(with.noData == 0)
        #expect(with.readings > 5)
    }

    /// A CAN car answers back-to-back requests, so the K-line gap is switched off.
    struct CANCar: MockResponder {
        mutating func reply(to command: MockCommand, elapsed: TimeInterval) -> String {
            switch command.normalized {
            case "ATDPN": return "A6"
            case "ATDP": return "AUTO, ISO 15765-4 (CAN 11/500)"
            case "0100": return "41 00 08 04 00 00"
            case "0105": return "41 05 7B"
            case "010D": return "41 0D 30"
            default: return ScriptedResponder.defaultReply(command)
            }
        }
    }

    @Test func busGapOffOnCANCars() async {
        var config = fastConfig()
        config.timeouts.busRequestGap = .milliseconds(60)
        let manager = ConnectionManager(transport: MockTransport(responder: CANCar()), configuration: config)
        await manager.setPollRequests([PollRequest(key: .pid(0x05), rate: 20)])
        await manager.start()
        _ = await waitFor(manager, timeout: .seconds(2)) { $0.contains { if case .state(.connected) = $0 { return true } else { return false } } }
        #expect(await manager.isKLine == false)
        #expect(await manager.busRequestGap == .zero)
        await manager.stop()
    }

    @Test func diagnosticsRequireConnection() async {
        let manager = ConnectionManager(transport: MockTransport(responder: SimulatedRSX()))
        await #expect(throws: ELMError.self) { try await manager.readDiagnostics() }
        await #expect(throws: ELMError.self) { try await manager.clearCodes(ClearCodesConfirmation()) }
    }
}

@Suite struct LoggingTests {
    /// The fast timestamp reader agrees with ISO8601DateFormatter and rejects other formats.
    @Test func fastDateMatchesFormatter() throws {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        for s in ["2026-11-27T19:20:44.165Z", "2000-02-29T00:00:00.000Z", "2026-01-01T23:59:59.999Z", "1999-12-31T12:00:00.5Z"] {
            let fast = try #require(RawLogger.fastDate(Substring(s)))
            let slow = try #require(iso.date(from: s))
            #expect(abs(fast.timeIntervalSince(slow)) < 0.0005, "\(s)")
        }
        #expect(RawLogger.fastDate("2026-11-27T19:20:44.165+01:00") == nil)
        #expect(RawLogger.fastDate("not a date") == nil)
    }

    @Test func escapeRoundTrips() {
        let s = "41 05 7B\r\r back\\slash\n"
        #expect(RawLogger.unescape(RawLogger.escape(s)) == s)
    }

    @Test func writesAndParsesFile() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("obdkit-test-\(UUID()).log")
        defer { try? FileManager.default.removeItem(at: url) }
        let logger = RawLogger(fileURL: url)
        await logger.sent("0105")
        await logger.received("41 05 7B\r\r")
        await logger.note("link dropped")
        await logger.close()

        let entries = RawLogger.parse(try String(contentsOf: url, encoding: .utf8))
        #expect(entries.map(\.direction) == [.sent, .received, .note])
        #expect(entries[1].text == "41 05 7B\r\r")
    }

    @Test func elmLogsEveryExchange() async throws {
        let logger = RawLogger(fileURL: nil)
        let elm = ELM327(transport: MockTransport(responder: ScriptedResponder(["0105": "41 05 7B"])), logger: logger)
        try await elm.open()
        _ = try await elm.query(service: 0x01, pid: 0x05)
        let entries = await logger.recentEntries.filter { $0.direction != .note }
        #expect(entries.map(\.direction) == [.sent, .received])
        #expect(entries[0].text == "0105")
        #expect(entries[1].text.contains("41 05 7B"))
    }

    @Test func replayResponderReproducesALog() async throws {
        let log = """
        2026-11-26T18:55:00.000Z # link open: OBDLink CX
        2026-11-26T18:55:00.100Z > 0105
        2026-11-26T18:55:00.220Z < 41 05 7B\\r\\r
        2026-11-26T18:55:00.300Z > 0105
        2026-11-26T18:55:00.420Z < 41 05 7C\\r\\r
        """
        let elm = ELM327(transport: MockTransport(responder: ScriptedResponder.replaying(log: log)))
        try await elm.open()
        #expect(try await elm.query(service: 0x01, pid: 0x05) == [[0x41, 0x05, 0x7B]])
        #expect(try await elm.query(service: 0x01, pid: 0x05) == [[0x41, 0x05, 0x7C]])
        #expect(try await elm.query(service: 0x01, pid: 0x05) == [[0x41, 0x05, 0x7C]])
    }

    @Test func csvExport() {
        let readings = [
            Reading(pid: 0x05, value: .number(90), raw: [0x41, 0x05, 0x82], timestamp: Date(timeIntervalSince1970: 0)),
            Reading(pid: 0x03, value: .fuelSystem(FuelSystemStatus(a: 2, b: 0)), raw: [0x41, 0x03, 0x02, 0x00],
                    timestamp: Date(timeIntervalSince1970: 1)),
        ]
        let lines = ReadingCSV.csv(for: readings, prefs: .us).split(separator: "\n")
        #expect(lines[0] == "timestamp,pid,name,value,unit,raw")
        #expect(lines[1] == "1970-01-01T00:00:00.000Z,05,Coolant temperature,194.000,°F,41 05 82")
        #expect(lines[2].contains("CLOSED"))
        #expect(ReadingCSV.escape("a,b") == "\"a,b\"")

        let merged = ReadingCSV.csv(for: readings, battery: [(Date(timeIntervalSince1970: 0.5), 14.4)], prefs: .us)
            .split(separator: "\n")
        #expect(merged[2] == "1970-01-01T00:00:00.500Z,ATRV,Battery voltage (adapter),14.400,V,")
        #expect(merged.count == 4)
    }
}
