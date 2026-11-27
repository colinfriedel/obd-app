import Foundation
import Testing
@testable import OBDKit

@Suite struct AlertEngineTests {
    let t0 = Date(timeIntervalSince1970: 1_000_000)
    func at(_ s: Double) -> Date { t0.addingTimeInterval(s) }

    /// Coolant in °C: amber 100, red 105, 10 s minimum.
    func coolantEngine() -> AlertEngine<String> {
        AlertEngine(rules: ["coolant": .init(thresholds: AlertThresholds(amberHigh: 100, redHigh: 105), minDuration: 10)])
    }

    @Test func thresholdLevels() {
        let t = AlertThresholds(redLow: 12.8, amberLow: 13.2, amberHigh: 14.8, redHigh: 15.0)
        #expect(t.level(for: 14.2).0 == .normal)
        #expect(t.level(for: 13.0) == (.caution, .low))
        #expect(t.level(for: 12.5) == (.alert, .low))
        #expect(t.level(for: 14.9) == (.caution, .high))
        #expect(t.level(for: 15.2) == (.alert, .high))
    }

    @Test func blipDoesNotFire() {
        var e = coolantEngine()
        #expect(e.update("coolant", value: 101, at: at(0)).isEmpty)
        #expect(e.update("coolant", value: 101, at: at(5)).isEmpty)
        #expect(e.update("coolant", value: 95, at: at(6)).isEmpty)
        #expect(e.update("coolant", value: 101, at: at(12)).isEmpty)   // timer restarted
        #expect(e.active.isEmpty)
    }

    @Test func firesAfterDurationThenEscalatesAndClears() throws {
        var e = coolantEngine()
        _ = e.update("coolant", value: 101, at: at(0))
        let raised = e.update("coolant", value: 102, at: at(10))
        guard case .raised(let a) = try #require(raised.first) else { Issue.record("no raise"); return }
        #expect(a.level == .caution && a.direction == .high)

        _ = e.update("coolant", value: 106, at: at(11))
        let escalated = e.update("coolant", value: 107, at: at(21))
        guard case .raised(let b) = try #require(escalated.first) else { Issue.record("no escalate"); return }
        #expect(b.level == .alert)

        #expect(e.update("coolant", value: 95, at: at(22)).isEmpty)    // needs 5 s back in range
        #expect(e.update("coolant", value: 95, at: at(27)) == [.cleared("coolant", at(27))])
    }

    @Test func staleFreezesState() {
        var e = coolantEngine()
        _ = e.update("coolant", value: 101, at: at(0))
        #expect(e.update("coolant", value: 101, stale: true, at: at(30)).isEmpty)
        #expect(e.update("coolant", value: nil, at: at(31)).isEmpty)
        #expect(e.update("coolant", value: 101, at: at(32)).count == 1)  // started at 0, still out
    }

    @Test func batteryNeedsEngineRunning() {
        var e = AlertEngine<String>(rules: ["battery": .init(
            thresholds: AlertThresholds(redLow: 12.8, amberLow: 13.2), minDuration: 30, requiresEngineRunning: true)])
        #expect(e.update("battery", value: 12.0, engineRunning: false, at: at(0)).isEmpty)
        #expect(e.update("battery", value: 12.0, engineRunning: false, at: at(60)).isEmpty)
        _ = e.update("battery", value: 12.5, engineRunning: true, at: at(61))
        #expect(e.update("battery", value: 12.5, engineRunning: true, at: at(91)).count == 1)
        #expect(e.update("battery", value: 12.0, engineRunning: false, at: at(92)) == [.cleared("battery", at(92))])
    }

    @Test func editingARuleClearsItsAlert() {
        var e = coolantEngine()
        _ = e.update("coolant", value: 101, at: at(0))
        _ = e.update("coolant", value: 101, at: at(10))
        #expect(e.active["coolant"] != nil)
        e.setRules(["coolant": .init(thresholds: AlertThresholds(amberHigh: 110, redHigh: 115), minDuration: 10)])
        #expect(e.active.isEmpty)
        e.setRules(e.rules)   // unchanged rules keep state
        _ = e.update("coolant", value: 111, at: at(11))
        #expect(e.update("coolant", value: 111, at: at(21)).count == 1)
    }

    @Test func learnerSummary() throws {
        var l = NormalRangeLearner<String>(capacity: 500)
        #expect(l.summary("coolant") == nil)
        for i in 0..<200 { l.add("coolant", 88 + Double(i % 10) * 0.5) }   // 88-92.5
        l.add("coolant", 120)                                                // one blip
        let s = try #require(l.summary("coolant"))
        #expect(s.low == 88 && s.high == 92.5)
        #expect((89.5...91).contains(s.typical))
        #expect(abs(s.minutes - 201 * 5 / 60) < 0.01)
    }
}
