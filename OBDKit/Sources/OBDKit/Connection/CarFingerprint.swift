import Foundation

/// Tells "your car" apart from a guest car without a VIN (the RSX has no Mode 09): the
/// protocol plus the set of readings the engine computer reports. Both are fixed by the
/// car's ECU, so the same car gives the same fingerprint every connection, and a different
/// make or generation almost never does.
public struct CarFingerprint: Codable, Sendable, Equatable {
    /// Protocol family as shown in the status strip ("ISO 9141", "ISO 15765 (CAN)").
    public var protocolName: String
    /// Supported Mode 01 PIDs, without the 00/20/40… bitmap PIDs.
    public var supportedPIDs: Set<UInt8>

    public init(protocolName: String, supportedPIDs: Set<UInt8>) {
        self.protocolName = protocolName
        self.supportedPIDs = supportedPIDs.filter { $0 % 0x20 != 0 }
    }

    /// PIDs that may differ between connections of the same car before it counts as another
    /// car (a reading reported only once warm, say).
    public static let tolerance = 2

    public func matches(_ other: CarFingerprint) -> Bool {
        protocolName == other.protocolName
            && supportedPIDs.symmetricDifference(other.supportedPIDs).count <= Self.tolerance
    }

    /// "ISO 9141 · 16 readings"
    public var summary: String { "\(protocolName) · \(supportedPIDs.count) readings" }

    /// Colin's 2003 RSX, from the first real connections (docs/FIRST_CONNECTION.md).
    public static let rsx2003 = CarFingerprint(
        protocolName: "ISO 9141",
        supportedPIDs: [0x01, 0x03, 0x04, 0x05, 0x06, 0x07, 0x0B, 0x0C, 0x0D, 0x0E, 0x0F,
                        0x11, 0x13, 0x15, 0x1C, 0x34])
}
