import Foundation
import Testing
@testable import OBDKit

/// Decoders and the session logic checked against raw logs from the real car
/// (2003 RSX, OBDLink CX, ISO 9141-2), recorded Nov 27, 2026.
///
/// - `rsx-1-every-other-nodata.log`: before the bus gap fix. Every request sent right after
///   a reply came back NO DATA, and coolant and speed were dropped.
/// - `rsx-2-engine-off.log`: ignition on, engine off, after a short drive.
/// - `rsx-3-warm-idle.log`: warm idle, closed loop, with a connection report.
@Suite struct RealCarLogTests {
    static func fixture(_ name: String) throws -> String {
        let url = try #require(Bundle.module.url(forResource: name, withExtension: "log", subdirectory: "Fixtures"))
        return try String(contentsOf: url, encoding: .utf8)
    }

    /// Every (command, reply) pair in a log.
    static func exchanges(_ log: String) -> [(command: String, reply: String)] {
        var result: [(String, String)] = []
        var pending: String?
        for entry in RawLogger.parse(log) {
            switch entry.direction {
            case .sent: pending = entry.text
            case .received:
                if let c = pending { result.append((c, ELMParser.stripPrompt(entry.text))) }
                pending = nil
            case .note: continue
            }
        }
        return result
    }

    /// Every Mode 01 frame the car sent, decoded, in log order.
    static func readings(_ log: String) throws -> [(pid: UInt8, frame: [UInt8], value: PIDValue)] {
        var result: [(UInt8, [UInt8], PIDValue)] = []
        for (command, reply) in exchanges(log) {
            let cmd = MockCommand(command).normalized
            guard cmd.count == 4, cmd.hasPrefix("01"), let pid = UInt8(cmd.dropFirst(2), radix: 16),
                  let frames = try? ELMParser.obdFrames(from: reply, command: command, mode: 0x01, pid: pid),
                  PIDRegistry.definition(for: pid) != nil else { continue }
            for frame in frames {
                let value = try #require(PIDRegistry.decode(frame: frame),
                                         "PID \(String(format: "%02X", pid)) failed to decode \(frame)")
                result.append((pid, frame, value.value))
            }
        }
        return result
    }

    static let names = ["rsx-1-every-other-nodata", "rsx-2-engine-off", "rsx-3-warm-idle"]

    static let rsxSupported: Set<UInt8> = [0x01, 0x03, 0x04, 0x05, 0x06, 0x07, 0x0B, 0x0C, 0x0D, 0x0E,
                                           0x0F, 0x11, 0x13, 0x15, 0x1C, 0x34]

    // MARK: Decoders

    @Test(arguments: names) func everyReplyDecodes(name: String) throws {
        let readings = try Self.readings(Self.fixture(name))
        #expect(readings.count > 20)
        for r in readings {
            guard let n = r.value.primary, let def = PIDRegistry.definition(for: r.pid) else { continue }
            // Lambda reads ~2.0 with the engine off (no reading); everything else stays in range.
            let range = r.pid == 0x34 ? 0.5...2.0 : def.gaugeRange
            #expect(range.contains(n), "PID \(String(format: "%02X", r.pid)) = \(n) from \(r.frame)")
        }
    }

    /// Log export › Share all logs turns each raw log into a CSV.
    @Test(arguments: names) func rawLogToCSV(name: String) throws {
        let log = try Self.fixture(name)
        let samples = ReadingCSV.samples(fromRawLog: log)
        #expect(samples.readings.count == (try Self.readings(log)).count)
        #expect(!samples.battery.isEmpty)
        #expect(samples.battery.allSatisfy { (11...15.5).contains($0.volts) })
        let csv = ReadingCSV.csv(fromRawLog: log, prefs: .us)
        let lines = csv.split(separator: "\n")
        #expect(lines.first == Substring(ReadingCSV.header))
        #expect(lines.count == samples.readings.count + samples.battery.count + 1)
        #expect(lines.contains { $0.contains(",ATRV,") })
        #expect(lines.contains { $0.contains(",05,Coolant temperature,") && $0.contains("°F") })
    }

    @Test func supportedPIDBitmaps() {
        let low = SupportedPIDs.decode(base: 0x00, data: [0xBE, 0x3E, 0xA8, 0x11])
        let high = SupportedPIDs.decode(base: 0x20, data: [0x00, 0x00, 0x10, 0x00])
        #expect(low.union(high).filter { $0 % 0x20 != 0 } == Self.rsxSupported)
    }

    @Test func warmIdleValues() throws {
        let readings = try Self.readings(Self.fixture("rsx-3-warm-idle"))
        func last(_ pid: UInt8) throws -> PIDValue { try #require(readings.last { $0.pid == pid }?.value) }
        func number(_ pid: UInt8) throws -> Double { try #require(try last(pid).primary) }

        #expect(try number(0x05) == 84)                      // coolant, °C
        #expect(try number(0x0C) == 700.25)                  // RPM
        #expect(try number(0x0B) == 28)                      // MAP, kPa
        #expect(try number(0x0E) == 8)                       // timing, °
        #expect(abs(try number(0x07) - -2.34) < 0.01)        // LTFT
        #expect(abs(try number(0x04) - 27.06) < 0.01)        // load
        #expect(try last(0x03) == .fuelSystem(FuelSystemStatus(a: 0x02, b: 0x00)))
        #expect(try last(0x15) == .oxygenSensor(volts: 0.72, trim: 0.78125))
    }

    /// The upstream air-fuel sensor at warm idle: lambda within 1 % of 1.00, and the sensor
    /// current's sign agrees with it (negative when rich, positive when lean). That agreement
    /// is what confirms the PID 34 formula against the car.
    @Test func airFuelSensorAtIdle() throws {
        let samples = try Self.readings(Self.fixture("rsx-3-warm-idle")).compactMap { r -> (Double, Double)? in
            if case .wideRangeOxygenCurrent(let lambda, let ma) = r.value { return (lambda, ma) }
            return nil
        }
        #expect(samples.count >= 6)
        for (lambda, ma) in samples {
            #expect((0.99...1.01).contains(lambda))
            #expect(abs(ma) < 0.5)
            if abs(lambda - 1) > 0.001 { #expect((lambda < 1) == (ma < 0), "lambda \(lambda), \(ma) mA") }
        }
    }

    @Test func engineOffValues() throws {
        let readings = try Self.readings(Self.fixture("rsx-2-engine-off"))
        #expect(readings.last { $0.pid == 0x0C }?.value.primary == 0)        // RPM 0
        #expect(readings.last { $0.pid == 0x0B }?.value.primary == 100)      // MAP = atmosphere
        #expect(readings.last { $0.pid == 0x34 }.map { $0.value.primary! > 1.99 } == true)
    }

    // MARK: Session replay

    @Test func replayWarmIdleSession() async throws {
        let responder = ScriptedResponder.replaying(log: try Self.fixture("rsx-3-warm-idle"))
        var config = ConnectionManager.Configuration()
        config.timeouts.busRequestGap = .zero
        let manager = ConnectionManager(transport: MockTransport(responder: responder), configuration: config)
        await manager.setPollRequests([PollRequest(key: .pid(0x05), rate: 5), PollRequest(key: .pid(0x34), rate: 5)])
        await manager.start()
        let events = await collect(manager, timeout: .seconds(5)) { e in
            Set(e.readings.map(\.pid)).isSuperset(of: [0x05, 0x34])
        }
        await manager.stop()
        #expect(events.states.contains(.connected(protocolName: "ISO 9141")))
        #expect(await manager.supportedPIDs == Self.rsxSupported)
        #expect(events.readings.contains { $0.pid == 0x05 && $0.value.primary == 84 })
    }

    /// The first drive, replayed: coolant answers, then NO DATA every other time. It must
    /// never be dropped again (it froze at 59 °F on the car).
    @Test func alternatingNoDataNeverDropsCoolant() async throws {
        let responder = ScriptedResponder.replaying(log: try Self.fixture("rsx-1-every-other-nodata"))
        var config = ConnectionManager.Configuration()
        config.timeouts.busRequestGap = .zero
        config.timeouts.busInit = .seconds(1)
        config.ecuRetryInterval = .milliseconds(20)
        let manager = ConnectionManager(transport: MockTransport(responder: responder), configuration: config)
        await manager.setPollRequests([PollRequest(key: .pid(0x05), rate: 20), PollRequest(key: .pid(0x0D), rate: 20)])
        await manager.start()
        let events = await collect(manager, timeout: .seconds(2)) { _ in false }
        await manager.stop()
        #expect(events.readings.contains { $0.pid == 0x05 })
        #expect(!events.contains { if case .pidDropped(0x05) = $0 { true } else { false } })
        #expect(!events.contains { if case .pidDropped(0x0D) = $0 { true } else { false } })
    }

    func collect(_ manager: ConnectionManager, timeout: Duration,
                 until predicate: @escaping @Sendable ([OBDEvent]) -> Bool) async -> [OBDEvent] {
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
}

private extension Array where Element == OBDEvent {
    var readings: [Reading] { compactMap { if case .reading(let r) = $0 { r } else { nil } } }
    var states: [ConnectionState] { compactMap { if case .state(let s) = $0 { s } else { nil } } }
}
