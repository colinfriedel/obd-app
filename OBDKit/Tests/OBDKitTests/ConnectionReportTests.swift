import Foundation
import Testing
@testable import OBDKit

@Suite struct BLEChunkingTests {
    @Test func splitsAtMaxLength() {
        let data = Data("ATSP0\r0100\r".utf8)
        let chunks = BLETransport.chunks(data, maxLength: 4)
        #expect(chunks.map(\.count) == [4, 4, 3])
        #expect(chunks.reduce(Data(), +) == data)
    }

    @Test func shortCommandIsOneChunk() {
        #expect(BLETransport.chunks(Data("0105\r".utf8), maxLength: 20).count == 1)
    }

    @Test func emptyAndDegenerate() {
        #expect(BLETransport.chunks(Data(), maxLength: 20).isEmpty)
        #expect(BLETransport.chunks(Data([1, 2, 3]), maxLength: 0) == [Data([1, 2, 3])])
    }
}

@Suite struct ConnectionReportTests {
    @Test func o2FormatDetection() {
        #expect(ConnectionReport.o2Format(for: [0x05, 0x14, 0x15]) == .narrowband)
        #expect(ConnectionReport.o2Format(for: [0x05, 0x24]) == .wideRange)
        #expect(ConnectionReport.o2Format(for: [0x34]) == .wideRange)
        #expect(ConnectionReport.o2Format(for: [0x14, 0x24]) == .both)
        #expect(ConnectionReport.o2Format(for: [0x13, 0x15, 0x34]) == .wideRange)   // the RSX
        #expect(ConnectionReport.o2Format(for: [0x05]) == .notReported)
    }

    @Test func parsesKLineVIN() {
        // "JH4DC54" + "873S000001" split across K-line frames: 49 02 seq + 4 bytes.
        let vin = Array("JH4DC54873S000001".utf8)
        var frames: [[UInt8]] = [[0x49, 0x02, 0x01, 0x00, 0x00, 0x00, vin[0]]]
        var i = 1, seq: UInt8 = 2
        while i < vin.count {
            frames.append([0x49, 0x02, seq] + vin[i..<min(i + 4, vin.count)])
            i += 4
            seq += 1
        }
        #expect(ConnectionReport.parseVIN(frames: frames) == "JH4DC54873S000001")
        #expect(ConnectionReport.parseVIN(frames: []) == nil)
    }

    @Test func runsAgainstSimulatedCar() async throws {
        var config = ConnectionManager.Configuration()
        config.timeouts.command = .milliseconds(300)
        let manager = ConnectionManager(transport: MockTransport(responder: SimulatedRSX(startWarm: true)), configuration: config)
        await manager.start()
        let deadline = Date().addingTimeInterval(5)
        while await !manager.state.isLive, Date() < deadline { try await Task.sleep(for: .milliseconds(20)) }

        let report = try await manager.runConnectionReport()
        await manager.stop()

        #expect(report.isSimulated)
        #expect(report.batteryVoltage != nil)
        #expect(report.protocolNumber == "A5")
        #expect(report.supportedPIDs == SimulatedRSX.supportedMode01)
        #expect(report.o2Format == .narrowband)
        #expect(report.o2SensorsPresent == "B1S1, B1S2")
        #expect(report.vin == nil)   // the simulator, like many 2003 K-line cars, has no Mode 09
        #expect(report.averageLatencyMs != nil)
        #expect(Set(report.samples.map(\.pid)).isSuperset(of: [0x05, 0x0C, 0x14]))
        // PID 01 (monitor status) has no Mode 01 live decoder; it's read on the Codes screen.
        #expect(report.undecodedPIDs == [0x01])
        let summary = report.textSummary()
        #expect(summary.contains("SIMULATED"))
        #expect(summary.contains("> ATRV"))
    }

    @Test func requiresConnection() async {
        let manager = ConnectionManager(transport: MockTransport(responder: SimulatedRSX()))
        await #expect(throws: ELMError.self) { try await manager.runConnectionReport() }
    }
}
