import Foundation

/// The app is read-only by design. This policy is the single gate that decides
/// which commands may go to the adapter.
///
/// Allowed: adapter configuration (AT/ST) and OBD read services
/// 01 (live data), 02 (freeze frame), 03 (stored codes), 07 (pending codes), 09 (vehicle info).
/// Service 04 (clear codes) is allowed only with a ``ClearCodesConfirmation``.
/// Everything else (writes, actuator tests, service 08, Honda-specific services) is refused.
public enum CommandPolicy {
    public static let readServices: Set<UInt8> = [0x01, 0x02, 0x03, 0x07, 0x09]
    public static let clearService: UInt8 = 0x04

    /// AT/ST commands that change persistent adapter settings or could interfere
    /// with the bus are refused even though they don't touch the car's computer.
    private static let refusedAdapterPrefixes = ["ATPP", "STSAVE", "STBR", "ATBRD", "ATMA", "STM", "ATCRA"]

    public enum Decision: Equatable, Sendable {
        case allowed
        case requiresClearConfirmation
        case refused(String)
    }

    public static func evaluate(_ command: String) -> Decision {
        let cmd = command.uppercased().filter { !$0.isWhitespace }
        guard !cmd.isEmpty else { return .refused("empty command") }
        if cmd.hasPrefix("AT") || cmd.hasPrefix("ST") {
            if refusedAdapterPrefixes.contains(where: cmd.hasPrefix) {
                return .refused("adapter command \(cmd) is not used by this app")
            }
            return .allowed
        }
        guard cmd.count >= 2, let service = UInt8(cmd.prefix(2), radix: 16),
              cmd.allSatisfy(\.isHexDigit) else {
            return .refused("not a hex OBD request: \(cmd)")
        }
        if readServices.contains(service) { return .allowed }
        if service == clearService { return cmd.count == 2 ? .requiresClearConfirmation : .refused("malformed clear request") }
        return .refused(String(format: "OBD service %02X is not allowed (read-only app)", service))
    }
}

/// Proof that the user saw the clear-codes warning (codes erased, readiness monitors
/// reset, car may fail smog until a drive cycle) and confirmed it.
/// Create one only from the confirmation sheet's destructive button.
public struct ClearCodesConfirmation: Sendable {
    public let confirmedAt: Date
    public init(userConfirmedAt date: Date = Date()) { confirmedAt = date }
}
