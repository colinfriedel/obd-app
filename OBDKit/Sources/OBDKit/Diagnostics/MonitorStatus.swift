import Foundation

/// Mode 01 PID 01: check-engine lamp state, stored code count and readiness monitors.
public struct MonitorStatus: Sendable, Equatable {
    public struct Monitor: Sendable, Equatable, Identifiable {
        public var id: String { name }
        public let name: String
        /// Whether the car has this monitor at all.
        public let available: Bool
        /// Whether it has finished its self-test since codes were last cleared.
        public let complete: Bool
        /// Continuous monitors (misfire, fuel, components) run all the time.
        public let continuous: Bool
    }

    /// Check-engine lamp (MIL) on.
    public let milOn: Bool
    public let storedCodeCount: Int
    public let isCompressionIgnition: Bool
    public let monitors: [Monitor]

    public var availableMonitors: [Monitor] { monitors.filter(\.available) }
    public var incompleteMonitors: [Monitor] { availableMonitors.filter { !$0.complete } }

    /// Decodes the four data bytes A B C D (spark-ignition layout; the RSX is gasoline).
    public init?(data: [UInt8]) {
        guard data.count >= 4 else { return nil }
        let a = data[0], b = data[1], c = data[2], d = data[3]
        milOn = a & 0x80 != 0
        storedCodeCount = Int(a & 0x7F)
        isCompressionIgnition = b & 0x08 != 0

        var list: [Monitor] = []
        let continuous = ["Misfire", "Fuel system", "Comprehensive components"]
        for (i, name) in continuous.enumerated() {
            list.append(Monitor(name: name,
                                available: b & (1 << i) != 0,
                                complete: b & (1 << (i + 4)) == 0,
                                continuous: true))
        }
        let sparkMonitors = ["Catalyst", "Heated catalyst", "EVAP system", "Secondary air system",
                             "A/C refrigerant", "Oxygen sensor", "Oxygen sensor heater", "EGR system"]
        let dieselMonitors = ["NMHC catalyst", "NOx/SCR monitor", "Reserved", "Boost pressure",
                              "Reserved", "Exhaust gas sensor", "PM filter", "EGR/VVT system"]
        let names = isCompressionIgnition ? dieselMonitors : sparkMonitors
        for (i, name) in names.enumerated() {
            list.append(Monitor(name: name,
                                available: c & (1 << i) != 0,
                                complete: d & (1 << i) == 0,
                                continuous: false))
        }
        monitors = list
    }
}

/// One freeze-frame snapshot (Mode 02, frame 0): the code that triggered it
/// and the readings captured at that moment.
public struct FreezeFrame: Sendable, Equatable {
    public let triggerCode: DTC?
    public let readings: [Reading]
}

/// Everything the Codes screen shows after "Read codes".
public struct DiagnosticsSnapshot: Sendable, Equatable {
    public let monitorStatus: MonitorStatus?
    public let stored: [DTC]
    public let pending: [DTC]
    public let freezeFrame: FreezeFrame?
    public let readAt: Date
}
