import Testing
@testable import OBDKit

@Suite struct CarFingerprintTests {
    @Test func rsxMatchesItselfEvenWhenColdWithoutPID34() {
        // The first real connection reported 15 PIDs (no 34) before the A/F sensor was ready.
        var cold = CarFingerprint.rsx2003.supportedPIDs
        cold.remove(0x34)
        #expect(CarFingerprint.rsx2003.matches(CarFingerprint(protocolName: "ISO 9141", supportedPIDs: cold)))
    }

    @Test func bitmapPIDsAreIgnored() {
        let withBitmaps = CarFingerprint(protocolName: "ISO 9141",
                                         supportedPIDs: CarFingerprint.rsx2003.supportedPIDs.union([0x00, 0x20]))
        #expect(withBitmaps == .rsx2003)
    }

    @Test func otherCarsAreGuests() {
        // A typical CAN car: different protocol, many more readings.
        let can = CarFingerprint(protocolName: "ISO 15765 (CAN)",
                                 supportedPIDs: [0x01, 0x03, 0x04, 0x05, 0x06, 0x07, 0x0B, 0x0C, 0x0D, 0x0E, 0x0F,
                                                 0x10, 0x11, 0x13, 0x15, 0x1C, 0x1F, 0x21, 0x2E, 0x33, 0x42, 0x46])
        #expect(!CarFingerprint.rsx2003.matches(can))
        // Another K-line Honda with a narrowband upstream sensor and no MAP.
        let civic = CarFingerprint(protocolName: "ISO 9141",
                                   supportedPIDs: [0x01, 0x03, 0x04, 0x05, 0x06, 0x07, 0x0C, 0x0D, 0x0E, 0x0F,
                                                   0x10, 0x11, 0x13, 0x14, 0x15, 0x1C])
        #expect(!CarFingerprint.rsx2003.matches(civic))
    }

    @Test func kLineProtocols() {
        #expect(OBDProtocol.isKLine(dpn: "A3"))
        #expect(OBDProtocol.isKLine(dpn: "5"))
        #expect(!OBDProtocol.isKLine(dpn: "A6"))
        #expect(!OBDProtocol.isKLine(dpn: "1"))
    }
}
