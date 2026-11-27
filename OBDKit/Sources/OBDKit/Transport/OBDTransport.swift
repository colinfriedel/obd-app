import Foundation

/// A byte pipe to an ELM327-compatible adapter (BLE, serial, TCP, or a mock).
///
/// Transports know nothing about OBD. They move bytes; the ``ELM327`` layer
/// turns those bytes into commands and responses (it waits for the `>` prompt).
public protocol OBDTransport: Sendable {
    /// A human-readable name for logs and the UI ("OBDLink CX", "Demo").
    var displayName: String { get }

    /// Whether this transport produces simulated data. The UI must label
    /// demo data clearly; real transports return `false`.
    var isSimulated: Bool { get }

    /// Opens the link and returns a stream of incoming bytes for this session.
    /// The stream finishes when the link drops or ``close()`` is called.
    func open() async throws -> AsyncStream<Data>

    /// Closes the link. Safe to call when already closed.
    func close() async

    /// Writes raw bytes. Implementations chunk as needed (BLE MTU).
    func write(_ data: Data) async throws
}

public enum TransportError: Error, Equatable, Sendable {
    case notOpen
    case unavailable(String)
    case disconnected
}
