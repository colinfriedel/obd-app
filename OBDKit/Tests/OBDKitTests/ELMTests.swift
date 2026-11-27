import Foundation
import Testing
@testable import OBDKit

@Suite struct ELMParserTests {
    @Test func stripsEchoSearchingAndBusInit() throws {
        let raw = "0100\rSEARCHING...\rBUS INIT: ...OK\r41 00 BE 3E B8 11\r\r"
        #expect(try ELMParser.lines(from: raw, command: "0100") == ["41 00 BE 3E B8 11"])
    }

    @Test func busInitOnSameLineAsData() throws {
        #expect(try ELMParser.lines(from: "BUS INIT: ...OK41 05 7B\r", command: "0105") == ["41 05 7B"])
    }

    @Test func echoWithResponseCountDigit() throws {
        #expect(try ELMParser.lines(from: "01051\r41 05 7B\r\r>", command: "01051") == ["41 05 7B"])
    }

    @Test func errorLines() {
        #expect(throws: ELMError.noData) { try ELMParser.lines(from: "NO DATA\r\r", command: "0142") }
        #expect(throws: ELMError.unableToConnect) { try ELMParser.lines(from: "SEARCHING...\rUNABLE TO CONNECT\r", command: "0100") }
        #expect(throws: ELMError.busInitError) { try ELMParser.lines(from: "BUS INIT: ...ERROR\r", command: "0100") }
        #expect(throws: ELMError.unknownCommand) { try ELMParser.lines(from: "?\r", command: "ATXX") }
        #expect(throws: ELMError.stopped) { try ELMParser.lines(from: "STOPPED\r", command: "0100") }
    }

    @Test func hexWithAndWithoutSpaces() throws {
        #expect(try ELMParser.bytes(fromHexLine: "41 05 7B") == [0x41, 0x05, 0x7B])
        #expect(try ELMParser.bytes(fromHexLine: "41057b") == [0x41, 0x05, 0x7B])
        #expect(throws: ELMError.self) { try ELMParser.bytes(fromHexLine: "41 0") }
        #expect(throws: ELMError.self) { try ELMParser.bytes(fromHexLine: "ZZ") }
    }

    @Test func framesFilterByModeAndPID() throws {
        let frames = try ELMParser.obdFrames(from: "41 05 7B\r41 0C 0B B8\r", command: "0105", mode: 0x01, pid: 0x05)
        #expect(frames == [[0x41, 0x05, 0x7B]])
    }

    @Test func mismatchedReplyIsMalformed() {
        #expect(throws: ELMError.self) {
            try ELMParser.obdFrames(from: "41 0C 0B B8\r", command: "0105", mode: 0x01, pid: 0x05)
        }
    }

    @Test func negativeResponse() {
        #expect(throws: ELMError.negativeResponse(mode: 0x01, code: 0x12)) {
            try ELMParser.obdFrames(from: "7F 01 12\r", command: "0142", mode: 0x01, pid: 0x42)
        }
        // 0x78 = response pending; the real answer follows.
        #expect((try? ELMParser.obdFrames(from: "7F 01 78\r41 05 7B\r", command: "0105", mode: 0x01, pid: 0x05)) == [[0x41, 0x05, 0x7B]])
    }

    @Test func voltage() {
        #expect(ELMParser.voltage(from: "12.6V\r\r>") == 12.6)
        #expect(ELMParser.voltage(from: "ATRV\r14.2V\r") == 14.2)
        #expect(ELMParser.voltage(from: "?\r") == nil)
    }

    @Test func promptAndNulStripped() {
        #expect(ELMParser.stripPrompt("41 05 7B\r\r>\0") == "41 05 7B\r\r")
    }
}

@Suite struct CommandPolicyTests {
    @Test func readServicesAllowed() {
        for cmd in ["0100", "01051", "020200", "03", "07", "0902", "ATZ", "ATRV", "STDI", "atsp0"] {
            #expect(CommandPolicy.evaluate(cmd) == .allowed, "\(cmd)")
        }
    }

    @Test func clearNeedsConfirmation() {
        #expect(CommandPolicy.evaluate("04") == .requiresClearConfirmation)
        #expect(CommandPolicy.evaluate("04 00") != .allowed)
    }

    @Test func writesRefused() {
        for cmd in ["08", "2E1234", "3101", "10 03", "27 01", "0A", "06", "ATPP 0C SV 23", "STSAVE", "hello"] {
            if case .refused = CommandPolicy.evaluate(cmd) { continue }
            Issue.record("\(cmd) should be refused")
        }
    }
}

@Suite struct ELM327Tests {
    func makeELM(_ responder: some MockResponder, options: MockTransport.Options = .init()) async throws -> (ELM327, MockTransport) {
        let transport = MockTransport(responder: responder, options: options)
        let elm = ELM327(transport: transport)
        try await elm.open()
        return (elm, transport)
    }

    @Test func initializeSendsSetupSequence() async throws {
        let (elm, transport) = try await makeELM(ScriptedResponder(["STDI": "OBDLink CX r1.0"]))
        let info = try await elm.initialize()
        #expect(info.elmVersion == "ELM327 v1.4b")
        #expect(info.isSTN)
        let sent = await transport.receivedCommands
        #expect(Array(sent.prefix(7)) == ["ATZ", "ATE0", "ATL0", "ATS1", "ATH0", "ATAT1", "ATSP0"])
    }

    @Test func plainELMHasNoSTN() async throws {
        let (elm, _) = try await makeELM(ScriptedResponder(["STDI": "?"]))
        #expect(try await elm.initialize().isSTN == false)
    }

    @Test func handlesChunkedReplies() async throws {
        var options = MockTransport.Options()
        options.chunkSize = 3   // BLE delivers small notifications
        let (elm, _) = try await makeELM(ScriptedResponder(["0105": "41 05 7B"]), options: options)
        let frames = try await elm.query(service: 0x01, pid: 0x05, expectedResponses: 1)
        #expect(frames == [[0x41, 0x05, 0x7B]])
    }

    @Test func commandsAreSerialized() async throws {
        var options = MockTransport.Options()
        options.latency = .milliseconds(5)
        let (elm, _) = try await makeELM(ScriptedResponder(["0105": "41 05 7B", "010C": "41 0C 0B B8"]), options: options)
        async let a = elm.query(service: 0x01, pid: 0x05)
        async let b = elm.query(service: 0x01, pid: 0x0C)
        let (fa, fb) = try await (a, b)
        #expect(fa == [[0x41, 0x05, 0x7B]])
        #expect(fb == [[0x41, 0x0C, 0x0B, 0xB8]])
    }

    @Test func timesOut() async throws {
        var options = MockTransport.Options()
        options.swallow = { $0.normalized == "0105" }
        let (elm, _) = try await makeELM(ScriptedResponder(["0105": "41 05 7B"]), options: options)
        await #expect(throws: ELMError.timeout) {
            try await elm.send("0105", timeout: .milliseconds(50))
        }
        // The adapter is still usable afterwards.
        #expect(try await elm.batteryVoltage() == 12.6)
    }

    @Test func refusesClearWithoutConfirmation() async throws {
        let (elm, transport) = try await makeELM(SimulatedRSX())
        await #expect(throws: ELMError.self) { try await elm.send("04") }
        #expect(await transport.receivedCommands.contains("04") == false)
    }

    @Test func clearsWithConfirmation() async throws {
        let (elm, transport) = try await makeELM(SimulatedRSX())
        try await elm.clearCodes(ClearCodesConfirmation())
        #expect(await transport.receivedCommands.last == "04")
    }

    @Test func linkDropFailsPendingCommand() async throws {
        var options = MockTransport.Options()
        options.swallow = { $0.normalized == "0105" }
        let (elm, transport) = try await makeELM(ScriptedResponder([String: String]()), options: options)
        Task {
            try? await Task.sleep(for: .milliseconds(30))
            await transport.simulateDisconnect()
        }
        await #expect(throws: TransportError.disconnected) {
            try await elm.send("0105", timeout: .seconds(2))
        }
        #expect(await elm.isOpen == false)
    }

    @Test func batteryVoltageViaATRV() async throws {
        let (elm, _) = try await makeELM(ScriptedResponder(["ATRV": "13.9V"]))
        #expect(try await elm.batteryVoltage() == 13.9)
    }
}
