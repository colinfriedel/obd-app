import Foundation
import Testing
@testable import OBDKit

@Suite struct DTCTests {
    @Test func decodesTwoByteForm() {
        #expect(DTC(a: 0x04, b: 0x20).code == "P0420")
        #expect(DTC(a: 0x01, b: 0x71).code == "P0171")
        #expect(DTC(a: 0x14, b: 0x56).code == "P1456")
        #expect(DTC(a: 0x26, b: 0x46).code == "P2646")
        #expect(DTC(a: 0x41, b: 0x23).code == "C0123")
        #expect(DTC(a: 0x90, b: 0x01).code == "B1001")
        #expect(DTC(a: 0xC1, b: 0x00).code == "U0100")
        #expect(DTC(a: 0x0A, b: 0xBC).code == "P0ABC")
    }

    @Test func roundTripsBytes() {
        for code in ["P0420", "P1456", "C0123", "B1001", "U0100", "P0ABC", "P3400"] {
            let dtc = DTC(code: code)!
            #expect(DTC(a: dtc.bytes.0, b: dtc.bytes.1) == dtc)
        }
    }

    @Test func validatesStrings() {
        #expect(DTC(code: "p0420")?.code == "P0420")
        #expect(DTC(code: "P042") == nil)
        #expect(DTC(code: "X0420") == nil)
        #expect(DTC(code: "P4420") == nil)
        #expect(DTC(code: "P04G0") == nil)
    }

    @Test func parsesKLineFrames() {
        let frames: [[UInt8]] = [
            [0x43, 0x04, 0x20, 0x01, 0x71, 0x03, 0x01],
            [0x43, 0x14, 0x56, 0x00, 0x00, 0x00, 0x00],
        ]
        #expect(DTC.parse(frames: frames, service: 0x03).map(\.code) == ["P0420", "P0171", "P0301", "P1456"])
    }

    @Test func emptyAndPaddingFrames() {
        #expect(DTC.parse(frames: [[0x43, 0, 0, 0, 0, 0, 0]], service: 0x03).isEmpty)
        #expect(DTC.parse(frames: [[0x47, 0x01, 0x41, 0, 0, 0, 0]], service: 0x07).map(\.code) == ["P0141"])
        // Frames for another service are ignored.
        #expect(DTC.parse(frames: [[0x47, 0x01, 0x41, 0, 0, 0, 0]], service: 0x03).isEmpty)
    }

    @Test func parsesCANStyleCountByte() {
        #expect(DTC.parse(frames: [[0x43, 0x02, 0x04, 0x20, 0x01, 0x71]], service: 0x03).map(\.code) == ["P0420", "P0171"])
    }

    @Test func manufacturerSpecific() {
        #expect(DTC(code: "P1456")!.isManufacturerSpecific)
        #expect(!DTC(code: "P0420")!.isManufacturerSpecific)
        #expect(!DTC(code: "P2646")!.isManufacturerSpecific)
        #expect(DTC(code: "B1001")!.isManufacturerSpecific)
    }
}

@Suite struct DTCDatabaseTests {
    @Test func bundledDatabaseLoads() {
        #expect(DTCDatabase.shared.count > 90)
    }

    @Test func knownCode() {
        let info = DTCDatabase.shared.info(for: DTC(code: "P0420")!)
        #expect(info.description.contains("Catalytic converter"))
        #expect(!info.likelyCauses.isEmpty)
        #expect(info.confidence == .high)
    }

    @Test func hondaCodeIsMediumConfidence() {
        #expect(DTCDatabase.shared.info(for: DTC(code: "P1456")!).confidence == .medium)
    }

    @Test func unknownCodeFallsBackToCategory() {
        let misfire = DTCDatabase.shared.info(for: DTC(code: "P0399")!)
        #expect(misfire.confidence == .categoryOnly)
        #expect(misfire.description == "Ignition system or misfire")
        let honda = DTCDatabase.shared.info(for: DTC(code: "P1999")!)
        #expect(honda.description.hasPrefix("Manufacturer-specific powertrain"))
        #expect(DTCDatabase.shared.info(for: DTC(code: "B1234")!).description.contains("SRS"))
    }

    @Test func everyEntryIsAValidCode() throws {
        let url = try #require(Bundle.module.url(forResource: "dtc_codes", withExtension: "json"))
        let json = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [String: Any]
        let codes = (json["codes"] as! [String: Any]).keys
        for code in codes { #expect(DTC(code: code) != nil, "\(code)") }
    }
}

@Suite struct MonitorStatusTests {
    @Test func decodesMILAndMonitors() throws {
        let s = try #require(MonitorStatus(data: [0x81, 0x07, 0x65, 0x04]))
        #expect(s.milOn)
        #expect(s.storedCodeCount == 1)
        #expect(!s.isCompressionIgnition)
        #expect(s.availableMonitors.map(\.name) == [
            "Misfire", "Fuel system", "Comprehensive components",
            "Catalyst", "EVAP system", "Oxygen sensor", "Oxygen sensor heater",
        ])
        #expect(s.incompleteMonitors.map(\.name) == ["EVAP system"])
    }

    @Test func afterClearEverythingIsIncomplete() throws {
        let s = try #require(MonitorStatus(data: [0x00, 0x07, 0x65, 0x65]))
        #expect(!s.milOn)
        #expect(s.incompleteMonitors.count == 4)
    }

    @Test func continuousIncompleteBits() throws {
        let s = try #require(MonitorStatus(data: [0x00, 0x17, 0x00, 0x00]))
        #expect(s.incompleteMonitors.map(\.name) == ["Misfire"])
    }

    @Test func tooShort() {
        #expect(MonitorStatus(data: [0x00, 0x00]) == nil)
    }
}
