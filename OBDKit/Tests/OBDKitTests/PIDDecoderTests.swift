import Testing
@testable import OBDKit

/// One test per decoder, using hand-worked J1979 examples.
@Suite struct PIDDecoderTests {
    func value(_ frame: [UInt8]) -> PIDValue? { PIDRegistry.decode(frame: frame)?.value }
    func number(_ frame: [UInt8]) -> Double? { value(frame)?.primary }

    @Test func load() {
        #expect(number([0x41, 0x04, 0xFF]) == 100)
        #expect(number([0x41, 0x04, 0x00]) == 0)
        #expect(abs(number([0x41, 0x04, 0x80])! - 50.196) < 0.01)
    }

    @Test func coolant() {
        #expect(number([0x41, 0x05, 0x7B]) == 83)     // 123 - 40
        #expect(number([0x41, 0x05, 0x00]) == -40)
        #expect(number([0x41, 0x05, 0xFF]) == 215)
    }

    @Test func fuelTrims() {
        #expect(number([0x41, 0x06, 0x80]) == 0)
        #expect(number([0x41, 0x06, 0x00]) == -100)
        #expect(abs(number([0x41, 0x07, 0xFF])! - 99.22) < 0.01)
        #expect(abs(number([0x41, 0x07, 0x83])! - 2.34) < 0.01)   // +2.3 %, adding fuel
    }

    @Test func manifoldPressure() {
        #expect(number([0x41, 0x0B, 0x21]) == 33)
    }

    @Test func rpm() {
        #expect(number([0x41, 0x0C, 0x0B, 0xB8]) == 750)   // 3000 / 4
        #expect(number([0x41, 0x0C, 0x1A, 0xF8]) == 1726)
        #expect(number([0x41, 0x0C, 0xFF, 0xFF]) == 16383.75)
    }

    @Test func speed() {
        #expect(number([0x41, 0x0D, 0x5A]) == 90)
    }

    @Test func timingAdvance() {
        #expect(number([0x41, 0x0E, 0x80]) == 0)
        #expect(number([0x41, 0x0E, 0x00]) == -64)
        #expect(number([0x41, 0x0E, 0x98]) == 12)
    }

    @Test func intakeAirTemp() {
        #expect(number([0x41, 0x0F, 0x44]) == 28)
    }

    @Test func maf() {
        #expect(number([0x41, 0x10, 0x01, 0x0E]) == 2.7)
        #expect(number([0x41, 0x10, 0xFF, 0xFF]) == 655.35)
    }

    @Test func throttle() {
        #expect(number([0x41, 0x11, 0xFF]) == 100)
        #expect(abs(number([0x41, 0x11, 0x26])! - 14.90) < 0.01)
    }

    @Test func narrowbandO2() {
        #expect(value([0x41, 0x14, 0xA4, 0x80]) == .oxygenSensor(volts: 0.82, trim: 0))
        // B = 0xFF means the sensor is not used for trim.
        #expect(value([0x41, 0x15, 0x82, 0xFF]) == .oxygenSensor(volts: 0.65, trim: nil))
    }

    @Test func wideRangeO2() {
        // lambda = 2/65536 * 0x8000 = 1.0; volts = 8/65536 * 0x4000 = 2.0
        #expect(value([0x41, 0x24, 0x80, 0x00, 0x40, 0x00]) == .wideRangeOxygen(lambda: 1.0, volts: 2.0))
        // PID 34, current type: lambda 1.0 at 0 mA; and the engine-off reply seen on the RSX.
        #expect(value([0x41, 0x34, 0x80, 0x00, 0x80, 0x00]) == .wideRangeOxygenCurrent(lambda: 1.0, milliamps: 0))
        #expect(value([0x41, 0x34, 0x73, 0x33, 0x7F, 0x80]) == .wideRangeOxygenCurrent(lambda: Double(0x7333) * 2 / 65536, milliamps: -0.5))
        let engineOff = value([0x41, 0x34, 0xFF, 0xFF, 0x00, 0x00])
        #expect(engineOff?.primary.map { $0 > 1.99 } == true)
    }

    @Test func fuelSystemStatus() {
        guard case .fuelSystem(let s) = value([0x41, 0x03, 0x02, 0x00]) else { Issue.record("not decoded"); return }
        #expect(s.system1 == .closedLoop)
        #expect(s.system2 == .notReported)
        guard case .fuelSystem(let cold) = value([0x41, 0x03, 0x01, 0x00]) else { return }
        #expect(cold.system1 == .openLoopColdEngine)
        guard case .fuelSystem(let decel) = value([0x41, 0x03, 0x04, 0x00]) else { return }
        #expect(decel.system1.shortDescription == "OPEN")
    }

    @Test func o2SensorsPresent() {
        #expect(value([0x41, 0x13, 0x03]) == .text("B1S1, B1S2"))
    }

    @Test func obdStandard() {
        #expect(value([0x41, 0x1C, 0x01]) == .text("OBD-II (CARB)"))
    }

    @Test func distancesAndRunTime() {
        #expect(number([0x41, 0x1F, 0x01, 0x2C]) == 300)
        #expect(number([0x41, 0x21, 0x00, 0x10]) == 16)
        #expect(number([0x41, 0x31, 0x02, 0x00]) == 512)
    }

    @Test func barometricAndModuleVoltage() {
        #expect(number([0x41, 0x33, 0x65]) == 101)
        #expect(number([0x41, 0x42, 0x37, 0x6E]) == 14.19)
    }

    @Test func freezeFrameLayout() {
        // Mode 02 has a frame-number byte before the data.
        #expect(number([0x42, 0x05, 0x00, 0x7B]) == 83)
    }

    @Test func shortFrameIsRejected() {
        #expect(PIDRegistry.decode(frame: [0x41, 0x0C, 0x0B]) == nil)
        #expect(PIDRegistry.decode(frame: [0x41, 0x05]) == nil)
        #expect(PIDRegistry.decode(frame: [0x43, 0x05, 0x7B]) == nil)
    }

    @Test func everyRegisteredPIDHasATest() {
        let tested: Set<UInt8> = [0x03, 0x04, 0x05, 0x06, 0x07, 0x0B, 0x0C, 0x0D, 0x0E, 0x0F, 0x10, 0x11,
                                  0x13, 0x14, 0x15, 0x1C, 0x1F, 0x21, 0x24, 0x31, 0x33, 0x34, 0x42]
        #expect(Set(PIDRegistry.all.map(\.code)) == tested)
    }

    @Test func simulatorEncodesWhatDecodersRead() {
        let state = SimulatedRSX.EngineState(t: 400)
        for pid in SimulatedRSX.supportedMode01 where PIDRegistry.definition(for: pid) != nil {
            let data = SimulatedRSX.encode(pid: pid, state: state)!
            #expect(PIDRegistry.decode(frame: [0x41, pid] + data) != nil, "PID \(pid)")
        }
        let coolant = PIDRegistry.decode(frame: [0x41, 0x05] + SimulatedRSX.encode(pid: 0x05, state: state)!)!
        #expect(abs(coolant.value.primary! - state.coolant) <= 0.5)
    }
}

@Suite struct SupportedPIDTests {
    @Test func decodesBitmap() {
        // BE 1F A8 13 is the classic J1979 example.
        let set = SupportedPIDs.decode(base: 0x00, data: [0xBE, 0x1F, 0xA8, 0x13])
        #expect(set == [0x01, 0x03, 0x04, 0x05, 0x06, 0x07, 0x0C, 0x0D, 0x0E, 0x0F, 0x10, 0x11,
                        0x13, 0x15, 0x1C, 0x1F, 0x20])
    }

    @Test func offsetBase() {
        #expect(SupportedPIDs.decode(base: 0x20, data: [0x80, 0x00, 0x00, 0x01]) == [0x21, 0x40])
    }

    @Test func simulatorBitmapRoundTrips() {
        let bytes = SimulatedRSX.bitmap(SimulatedRSX.supportedMode01, base: 0)
        #expect(SupportedPIDs.decode(base: 0, data: bytes) == SimulatedRSX.supportedMode01)
    }
}

@Suite struct UnitTests {
    @Test func conversions() {
        let f = UnitConverter.display(90, unit: .celsius, prefs: .us)
        #expect(f.value == 194 && f.symbol == "°F")
        #expect(abs(UnitConverter.display(100, unit: .kilometersPerHour, prefs: .us).value - 62.137) < 0.001)
        #expect(abs(UnitConverter.display(100, unit: .kilopascal, prefs: .us).value - 14.504) < 0.001)
        #expect(UnitConverter.display(90, unit: .celsius, prefs: .metric) == DisplayValue(value: 90, symbol: "°C"))
        #expect(UnitConverter.display(14.2, unit: .volts, prefs: .us).symbol == "V")
    }

    @Test func nativeIsInverseOfDisplay() {
        for unit in [OBDUnit.celsius, .kilometersPerHour, .kilopascal, .kilometers] {
            let d = UnitConverter.display(42, unit: unit, prefs: .us).value
            #expect(abs(UnitConverter.native(d, unit: unit, prefs: .us) - 42) < 1e-9)
        }
    }
}
