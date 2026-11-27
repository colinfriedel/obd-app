import Foundation

/// Decoders for SAE J1979 Mode 01 PIDs. A and B are the first and second data bytes.
/// Which of these the RSX actually answers is discovered on connection (``SupportedPIDs``).
public enum PIDRegistry {
    private static func a(_ d: [UInt8]) -> Double { Double(d[0]) }
    private static func ab(_ d: [UInt8]) -> Double { Double(d[0]) * 256 + Double(d[1]) }
    private static func percent(_ d: [UInt8]) -> PIDValue { .number(a(d) * 100 / 255) }
    private static func temp(_ d: [UInt8]) -> PIDValue { .number(a(d) - 40) }
    private static func trim(_ d: [UInt8]) -> PIDValue { .number((a(d) - 128) * 100 / 128) }

    private static func narrowbandO2(_ code: UInt8, name: String, short: String, tier: PIDTier,
                                     poll: PollClass, explanation: String) -> PIDDefinition {
        PIDDefinition(code: code, name: name, shortName: short, unit: .volts, dataBytes: 2,
                      gaugeRange: 0...1.0, tier: tier, pollClass: poll, explanation: explanation) { d in
            let volts = Double(d[0]) / 200
            let trim: Double? = d[1] == 0xFF ? nil : (Double(d[1]) - 128) * 100 / 128
            return .oxygenSensor(volts: volts, trim: trim)
        }
    }

    public static let all: [PIDDefinition] = [
        PIDDefinition(code: 0x03, name: "Fuel system status", shortName: "FUEL LOOP", unit: .none, dataBytes: 2,
                      gaugeRange: 0...1, tier: .diagnostic, pollClass: .slow,
                      explanation: "Whether the computer is using the O2 sensor to fine-tune fuel (closed loop) or running from fixed tables (open loop). Open loop is normal when cold, at full throttle and when coasting.") {
            .fuelSystem(FuelSystemStatus(a: $0[0], b: $0[1]))
        },
        PIDDefinition(code: 0x04, name: "Calculated engine load", shortName: "LOAD", unit: .percent, dataBytes: 1,
                      gaugeRange: 0...100, tier: .glance, pollClass: .medium,
                      explanation: "How hard the engine is working compared with its maximum at this RPM. Roughly 20-30 % at idle, near 100 % at full throttle.",
                      decoder: percent),
        PIDDefinition(code: 0x05, name: "Coolant temperature", shortName: "COOLANT", unit: .celsius, dataBytes: 1,
                      gaugeRange: -40...130, tier: .driveAlways, pollClass: .slow,
                      explanation: "Engine coolant temperature. The thermostat holds it steady once warm, so a stable mid-range reading is normal. The thing to watch is it climbing past your usual peak.",
                      decoder: temp),
        PIDDefinition(code: 0x06, name: "Short-term fuel trim, bank 1", shortName: "STFT", unit: .percent, dataBytes: 1,
                      gaugeRange: -25...25, tier: .driveAlways, pollClass: .fast,
                      explanation: "Moment-to-moment fuel correction. Positive means the computer is adding fuel (it sees lean), negative means removing fuel. It swings constantly; that is normal.",
                      decoder: trim),
        PIDDefinition(code: 0x07, name: "Long-term fuel trim, bank 1", shortName: "LTFT", unit: .percent, dataBytes: 1,
                      gaugeRange: -25...25, tier: .driveAlways, pollClass: .fast,
                      explanation: "The learned fuel correction. Near 0 is ideal. Drifting far positive (adding fuel) can mean a vacuum leak or weak fuel delivery; far negative can mean too much fuel. This is the trim worth noticing.",
                      decoder: trim),
        PIDDefinition(code: 0x0B, name: "Intake manifold pressure", shortName: "MAP", unit: .kilopascal, dataBytes: 1,
                      gaugeRange: 0...105, tier: .diagnostic, pollClass: .medium,
                      explanation: "Absolute pressure in the intake manifold. Low (strong vacuum, ~30 kPa) at idle, near atmospheric (~100 kPa) at full throttle.") {
            .number(a($0))
        },
        PIDDefinition(code: 0x0C, name: "Engine RPM", shortName: "RPM", unit: .rpm, dataBytes: 2,
                      gaugeRange: 0...8000, tier: .glance, pollClass: .medium,
                      explanation: "Engine speed. The car's tachometer already shows this, so it is off on Drive by default.") {
            .number(ab($0) / 4)
        },
        PIDDefinition(code: 0x0D, name: "Vehicle speed", shortName: "SPEED", unit: .kilometersPerHour, dataBytes: 1,
                      gaugeRange: 0...240, tier: .glance, pollClass: .medium,
                      explanation: "Road speed from the car's speed sensor. Used to integrate trip distance.") {
            .number(a($0))
        },
        PIDDefinition(code: 0x0E, name: "Timing advance", shortName: "TIMING", unit: .degrees, dataBytes: 1,
                      gaugeRange: -10...50, tier: .diagnostic, pollClass: .medium,
                      explanation: "Ignition timing before top dead center for cylinder 1. Drops briefly when the knock sensor hears pinging.") {
            .number(a($0) / 2 - 64)
        },
        PIDDefinition(code: 0x0F, name: "Intake air temperature", shortName: "INTAKE AIR", unit: .celsius, dataBytes: 1,
                      gaugeRange: -40...80, tier: .glance, pollClass: .slow,
                      explanation: "Temperature of the air entering the engine. A little above outside air while moving; rises in traffic and heat soak.",
                      decoder: temp),
        PIDDefinition(code: 0x10, name: "Mass air flow", shortName: "MAF", unit: .gramsPerSecond, dataBytes: 2,
                      gaugeRange: 0...150, tier: .diagnostic, pollClass: .medium,
                      explanation: "Air flow into the engine. A few g/s at idle, rising with RPM and throttle.") {
            .number(ab($0) / 100)
        },
        PIDDefinition(code: 0x11, name: "Throttle position", shortName: "THROTTLE", unit: .percent, dataBytes: 1,
                      gaugeRange: 0...100, tier: .glance, pollClass: .fast,
                      explanation: "Throttle opening. Closed throttle often reads 10-20 %, not 0, because of how the sensor is scaled.",
                      decoder: percent),
        PIDDefinition(code: 0x13, name: "O2 sensors present", shortName: "O2 PRESENT", unit: .none, dataBytes: 1,
                      gaugeRange: 0...1, tier: .diagnostic, pollClass: .slow,
                      explanation: "Which oxygen sensors the computer reports (bank and position).") { d in
            var names: [String] = []
            for bit in 0..<8 where d[0] & (1 << bit) != 0 {
                names.append("B\(bit / 4 + 1)S\(bit % 4 + 1)")
            }
            return .text(names.isEmpty ? "None" : names.joined(separator: ", "))
        },
        narrowbandO2(0x14, name: "O2 sensor, upstream (B1S1)", short: "O2 UP", tier: .driveAlways, poll: .fast,
                     explanation: "Upstream oxygen sensor (before the catalytic converter). A healthy narrowband sensor swings between about 0.1 and 0.9 V several times a second in closed loop. Stuck high, stuck low or slow switching is worth looking into."),
        narrowbandO2(0x15, name: "O2 sensor, downstream (B1S2)", short: "O2 DOWN", tier: .diagnostic, poll: .medium,
                     explanation: "Downstream oxygen sensor (after the catalytic converter). With a working converter it reads fairly steady, usually 0.5-0.8 V. If it mirrors the upstream sensor's swings, the converter may be tired."),
        PIDDefinition(code: 0x1C, name: "OBD standard", shortName: "OBD STD", unit: .none, dataBytes: 1,
                      gaugeRange: 0...1, tier: .diagnostic, pollClass: .slow,
                      explanation: "Which OBD standard the car's computer was certified to.") { d in
            let names: [UInt8: String] = [1: "OBD-II (CARB)", 2: "OBD (EPA)", 3: "OBD and OBD-II", 4: "OBD-I",
                                          5: "Not OBD compliant", 6: "EOBD", 7: "EOBD and OBD-II"]
            return .text(names[d[0]] ?? String(format: "Code %d", d[0]))
        },
        PIDDefinition(code: 0x1F, name: "Run time since start", shortName: "RUN TIME", unit: .seconds, dataBytes: 2,
                      gaugeRange: 0...3600, tier: .diagnostic, pollClass: .slow,
                      explanation: "Seconds since the engine started.") {
            .number(ab($0))
        },
        PIDDefinition(code: 0x21, name: "Distance with check-engine lamp on", shortName: "MIL DIST", unit: .kilometers, dataBytes: 2,
                      gaugeRange: 0...1000, tier: .diagnostic, pollClass: .slow,
                      explanation: "Distance driven since the check-engine lamp came on.") {
            .number(ab($0))
        },
        PIDDefinition(code: 0x24, name: "O2 sensor, wide-range (B1S1)", shortName: "A/F UP", unit: .ratio, dataBytes: 4,
                      gaugeRange: 0.5...1.5, tier: .driveAlways, pollClass: .fast,
                      explanation: "Wide-range air-fuel sensor reported as lambda: 1.00 is the ideal mixture, below 1 is rich, above 1 is lean. Unlike a narrowband sensor it does not swing between two extremes.") { d in
            let lambda = (Double(d[0]) * 256 + Double(d[1])) * 2 / 65536
            let volts = (Double(d[2]) * 256 + Double(d[3])) * 8 / 65536
            return .wideRangeOxygen(lambda: lambda, volts: volts)
        },
        PIDDefinition(code: 0x31, name: "Distance since codes cleared", shortName: "SINCE CLEAR", unit: .kilometers, dataBytes: 2,
                      gaugeRange: 0...5000, tier: .diagnostic, pollClass: .slow,
                      explanation: "Distance driven since trouble codes were last cleared. Useful for knowing whether readiness monitors have had time to run.") {
            .number(ab($0))
        },
        PIDDefinition(code: 0x33, name: "Barometric pressure", shortName: "BARO", unit: .kilopascal, dataBytes: 1,
                      gaugeRange: 60...110, tier: .diagnostic, pollClass: .slow,
                      explanation: "Outside air pressure. About 101 kPa at sea level, lower at altitude.") {
            .number(a($0))
        },
        PIDDefinition(code: 0x34, name: "Air-fuel sensor, upstream (B1S1)", shortName: "A/F UP", unit: .ratio, dataBytes: 4,
                      gaugeRange: 0.5...1.5, tier: .driveAlways, pollClass: .fast,
                      explanation: "The RSX's upstream air-fuel sensor (before the catalytic converter), reported as lambda: 1.00 is the ideal mixture, below 1 is rich, above 1 is lean. It hovers close to 1.00 when warm and cruising, drops below 1 under hard acceleration, and goes very lean when coasting with fuel cut. With the engine off it reads about 2.00, which means no reading.") { d in
            // J1979: lambda = (A*256+B) * 2/65536; current = (C*256+D)/256 - 128 mA.
            let lambda = (Double(d[0]) * 256 + Double(d[1])) * 2 / 65536
            let milliamps = (Double(d[2]) * 256 + Double(d[3])) / 256 - 128
            return .wideRangeOxygenCurrent(lambda: lambda, milliamps: milliamps)
        },
        PIDDefinition(code: 0x42, name: "Control module voltage", shortName: "ECU VOLTS", unit: .volts, dataBytes: 2,
                      gaugeRange: 10...16, tier: .diagnostic, pollClass: .slow,
                      explanation: "Supply voltage as the engine computer sees it. Battery voltage on the Drive screen comes from the adapter instead, which costs no K-line time.") {
            .number(ab($0) / 1000)
        },
    ]

    private static let byCode: [UInt8: PIDDefinition] = Dictionary(uniqueKeysWithValues: all.map { ($0.code, $0) })

    public static func definition(for code: UInt8) -> PIDDefinition? { byCode[code] }

    /// Definitions the car supports, sorted by tier then code.
    public static func supported(by set: Set<UInt8>) -> [PIDDefinition] {
        all.filter { set.contains($0.code) }.sorted { ($0.tier, $0.code) < ($1.tier, $1.code) }
    }

    /// Decodes a full Mode 01 frame (`41 pid data...`) or Mode 02 frame (`42 pid frame data...`).
    public static func decode(frame: [UInt8], timestamp: Date = Date()) -> Reading? {
        guard frame.count >= 3 else { return nil }
        let dataStart: Int
        switch frame[0] {
        case 0x41: dataStart = 2
        case 0x42: dataStart = 3
        default: return nil
        }
        let pid = frame[1]
        guard let def = byCode[pid], frame.count > dataStart else { return nil }
        let data = Array(frame[dataStart...])
        guard let value = def.decode(data) else { return nil }
        return Reading(pid: pid, value: value, raw: frame, timestamp: timestamp)
    }
}

/// Supported-PID bitmaps (PIDs 00, 20, 40...): bit 7 of byte A is PID base+1.
public enum SupportedPIDs {
    public static func decode(base: UInt8, data: [UInt8]) -> Set<UInt8> {
        guard data.count >= 4 else { return [] }
        var result = Set<UInt8>()
        for (byteIndex, byte) in data.prefix(4).enumerated() {
            for bit in 0..<8 where byte & (0x80 >> bit) != 0 {
                result.insert(base &+ UInt8(byteIndex * 8 + bit + 1))
            }
        }
        return result
    }
}
