import Foundation

/// Produces the text an ELM327 would print for one command (without echo or prompt).
/// Multiple lines are separated by `\r`.
public protocol MockResponder: Sendable {
    mutating func reply(to command: MockCommand, elapsed: TimeInterval) -> String
}

/// A command as the mock sees it: uppercased, spaces removed, and with any
/// trailing ELM "expected response count" digit split off (e.g. `01051` -> `0105`).
public struct MockCommand: Sendable, Equatable, CustomStringConvertible {
    public let raw: String
    public let normalized: String

    public init(_ raw: String) {
        self.raw = raw
        var n = raw.uppercased().filter { !$0.isWhitespace }
        // OBD requests are hex pairs; an odd-length hex request for modes 01/02
        // carries a trailing response-count digit.
        if !n.hasPrefix("AT"), !n.hasPrefix("ST"), n.count % 2 == 1,
           n.hasPrefix("01") || n.hasPrefix("02") {
            n.removeLast()
        }
        self.normalized = n
    }

    public var isAT: Bool { normalized.hasPrefix("AT") }
    public var description: String { normalized }
}

/// An in-memory adapter for tests and demo mode. It behaves like an ELM327 on
/// the wire: echoes commands until `ATE0`, ends every reply with `\r\r>`, and can
/// split output into small chunks the way BLE notifications arrive.
public actor MockTransport: OBDTransport {
    public struct Options: Sendable {
        /// Delay before each reply. K-line requests take ~100-150 ms on a real car.
        public var latency: Duration = .milliseconds(0)
        /// Split replies into chunks of this many bytes (0 = one chunk).
        public var chunkSize: Int = 0
        /// Drop the link after this many commands (for reconnect tests).
        public var disconnectAfterCommands: Int? = nil
        /// Never reply to commands that match this (for timeout tests).
        public var swallow: (@Sendable (MockCommand) -> Bool)? = nil
        public init() {}
    }

    public nonisolated let displayName: String
    public nonisolated let isSimulated = true

    private var responder: any MockResponder
    private var options: Options
    private var continuation: AsyncStream<Data>.Continuation?
    private var inputBuffer = ""
    private var echo = true
    private var commandCount = 0
    private var openedAt = Date()
    private var replyChain: Task<Void, Never>?

    /// Every command received, normalized. Handy for assertions.
    public private(set) var receivedCommands: [String] = []

    public init(displayName: String = "Mock adapter", responder: any MockResponder, options: Options = Options()) {
        self.displayName = displayName
        self.responder = responder
        self.options = options
    }

    public func setOptions(_ options: Options) { self.options = options }

    public func open() async throws -> AsyncStream<Data> {
        continuation?.finish()
        let (stream, cont) = AsyncStream<Data>.makeStream()
        continuation = cont
        inputBuffer = ""
        echo = true
        commandCount = 0
        openedAt = Date()
        return stream
    }

    public func close() async {
        replyChain?.cancel()
        continuation?.finish()
        continuation = nil
    }

    /// Simulates the adapter dropping off (out of range, unplugged).
    public func simulateDisconnect() {
        continuation?.finish()
        continuation = nil
    }

    public func write(_ data: Data) async throws {
        guard continuation != nil else { throw TransportError.notOpen }
        inputBuffer += String(decoding: data, as: UTF8.self)
        while let cr = inputBuffer.firstIndex(of: "\r") {
            let line = String(inputBuffer[..<cr])
            inputBuffer.removeSubrange(...cr)
            handle(line)
        }
    }

    private func handle(_ line: String) {
        let command = MockCommand(line)
        receivedCommands.append(command.normalized)
        commandCount += 1

        if let limit = options.disconnectAfterCommands, commandCount > limit {
            simulateDisconnect()
            return
        }
        if options.swallow?(command) == true { return }

        switch command.normalized {
        case "ATZ", "ATWS", "ATD": echo = true
        case "ATE0": echo = false
        case "ATE1": echo = true
        default: break
        }

        let body = responder.reply(to: command, elapsed: Date().timeIntervalSince(openedAt))
        var text = ""
        // ATE0 itself is echoed (the adapter echoes before applying it).
        if echo || command.normalized == "ATE0" { text += line + "\r" }
        text += body + "\r\r>"
        emit(text)
    }

    private func emit(_ text: String) {
        let bytes = Data(text.utf8)
        let latency = options.latency
        let chunkSize = options.chunkSize
        let previous = replyChain
        // Chain replies so they arrive in order even with latency.
        replyChain = Task { [weak self] in
            await previous?.value
            if latency > .zero { try? await Task.sleep(for: latency) }
            guard !Task.isCancelled else { return }
            await self?.deliver(bytes, chunkSize: chunkSize)
        }
    }

    private func deliver(_ bytes: Data, chunkSize: Int) {
        guard let continuation else { return }
        if chunkSize <= 0 {
            continuation.yield(bytes)
            return
        }
        var index = bytes.startIndex
        while index < bytes.endIndex {
            let end = bytes.index(index, offsetBy: chunkSize, limitedBy: bytes.endIndex) ?? bytes.endIndex
            continuation.yield(bytes.subdata(in: index..<end))
            index = end
        }
    }
}

// MARK: - Scripted responder

/// Replies from a fixed table: normalized command -> one or more replies.
/// With several replies, they are used in order and the last one repeats.
/// Unknown OBD commands get `NO DATA`; unknown AT commands get `OK`.
public struct ScriptedResponder: MockResponder {
    private var table: [String: [String]]
    private var cursor: [String: Int] = [:]

    public init(_ table: [String: [String]]) {
        var normalized: [String: [String]] = [:]
        for (key, value) in table { normalized[MockCommand(key).normalized] = value }
        self.table = normalized
    }

    public init(_ table: [String: String]) {
        self.init(table.mapValues { [$0] })
    }

    public mutating func reply(to command: MockCommand, elapsed: TimeInterval) -> String {
        guard let replies = table[command.normalized], !replies.isEmpty else {
            return Self.defaultReply(command)
        }
        let i = cursor[command.normalized, default: 0]
        cursor[command.normalized] = i + 1
        return replies[min(i, replies.count - 1)]
    }

    static func defaultReply(_ command: MockCommand) -> String {
        switch command.normalized {
        case "ATZ", "ATWS": return "\rELM327 v1.4b"
        case "ATI": return "ELM327 v1.4b"
        case "ATRV": return "12.6V"
        case "ATDPN": return "A5"
        case "ATDP": return "AUTO, ISO 14230-4 (KWP FAST)"
        default: return command.isAT || command.normalized.hasPrefix("ST") ? "OK" : "NO DATA"
        }
    }

    /// Builds a responder that replays the responses in a raw log written by ``RawLogger``.
    public static func replaying(log: String) -> ScriptedResponder {
        var table: [String: [String]] = [:]
        var lastCommand: String?
        for entry in RawLogger.parse(log) {
            switch entry.direction {
            case .sent:
                lastCommand = MockCommand(entry.text).normalized
            case .received:
                guard let cmd = lastCommand else { continue }
                table[cmd, default: []].append(ELMParser.stripPrompt(entry.text))
                lastCommand = nil
            case .note:
                continue
            }
        }
        var responder = ScriptedResponder([String: [String]]())
        responder.table = table
        return responder
    }
}
