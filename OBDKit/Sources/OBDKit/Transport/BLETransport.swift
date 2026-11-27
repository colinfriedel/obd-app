#if canImport(CoreBluetooth)
import CoreBluetooth
import Foundation

/// BLE UUIDs for the OBDLink CX UART service (spec section 6).
public enum OBDLinkBLE {
    public static var service: CBUUID { CBUUID(string: "FFF0") }
    /// Notify: data from the adapter.
    public static var notify: CBUUID { CBUUID(string: "FFF1") }
    /// Write: commands to the adapter (supports both write types).
    public static var write: CBUUID { CBUUID(string: "FFF2") }
}

/// An adapter seen while scanning.
public struct DiscoveredAdapter: Identifiable, Hashable, Sendable {
    public let id: UUID
    public let name: String
    public let rssi: Int
    /// Advertises the FFF0 service or has an OBDLink-like name.
    public let looksLikeOBD: Bool
}

public enum BluetoothState: Sendable, Equatable {
    case unknown, poweredOn, poweredOff, unauthorized, unsupported

    init(_ state: CBManagerState) {
        switch state {
        case .poweredOn: self = .poweredOn
        case .poweredOff: self = .poweredOff
        case .unauthorized: self = .unauthorized
        case .unsupported: self = .unsupported
        default: self = .unknown
        }
    }

    public var message: String? {
        switch self {
        case .poweredOn, .unknown: nil
        case .poweredOff: "Bluetooth is off. Turn it on in Control Center."
        case .unauthorized: "RSX Gauges isn't allowed to use Bluetooth. Allow it in Settings › RSX Gauges."
        case .unsupported: "This device doesn't support Bluetooth LE."
        }
    }
}

// MARK: - Transport

/// The OBDLink CX over Bluetooth LE.
///
/// Bytes go out on FFF2 in chunks no larger than `maximumWriteValueLength(for:)` and come back as
/// FFF1 notifications; the ``ELM327`` layer buffers them until the `>` prompt.
///
/// Pairing: the CX only accepts bonding for the first 5 minutes after it powers on, and it never
/// shows up in iOS Settings › Bluetooth. iOS asks to pair the first time we subscribe to FFF1.
/// All mutable state is confined to `queue`, which is also the CoreBluetooth delegate queue.
public final class BLETransport: NSObject, OBDTransport, @unchecked Sendable {
    public let displayName: String
    public let isSimulated = false
    public let peripheralID: UUID

    /// How long `open()` waits to find and connect to the adapter.
    public var connectTimeout: TimeInterval = 15

    private let queue = DispatchQueue(label: "OBDKit.BLETransport")
    private var central: CBCentralManager!
    private var peripheral: CBPeripheral?
    private var writeCharacteristic: CBCharacteristic?
    private var notifyCharacteristic: CBCharacteristic?
    private var stream: AsyncStream<Data>.Continuation?
    private var opening: CheckedContinuation<AsyncStream<Data>, Error>?
    private var openTimer: DispatchWorkItem?
    private var pendingChunks: [Data] = []
    private var wantsConnection = false

    public init(peripheralID: UUID, displayName: String = "OBDLink CX") {
        self.peripheralID = peripheralID
        self.displayName = displayName
        super.init()
        central = CBCentralManager(delegate: self, queue: queue)
    }

    // MARK: OBDTransport

    public func open() async throws -> AsyncStream<Data> {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<AsyncStream<Data>, Error>) in
            queue.async {
                if let previous = self.opening {
                    previous.resume(throwing: TransportError.unavailable("Superseded by a newer connection attempt"))
                }
                self.opening = continuation
                self.wantsConnection = true
                // Strong capture is fine: the item is cancelled and released in finishOpen/failOpen.
                let timer = DispatchWorkItem {
                    self.failOpen("Couldn't reach the adapter. Make sure it's plugged in and the car is nearby.")
                }
                self.openTimer = timer
                self.queue.asyncAfter(deadline: .now() + self.connectTimeout, execute: timer)
                self.connectIfPossible()
            }
        }
    }

    public func close() async {
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            queue.async {
                self.wantsConnection = false
                self.central.stopScan()
                if let p = self.peripheral { self.central.cancelPeripheralConnection(p) }
                self.teardown()
                self.failOpen("Closed")
                done.resume()
            }
        }
    }

    public func write(_ data: Data) async throws {
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
            queue.async {
                guard let peripheral = self.peripheral, let characteristic = self.writeCharacteristic,
                      peripheral.state == .connected else {
                    done.resume(throwing: TransportError.notOpen)
                    return
                }
                let withoutResponse = characteristic.properties.contains(.writeWithoutResponse)
                let type: CBCharacteristicWriteType = withoutResponse ? .withoutResponse : .withResponse
                let maxLength = max(1, peripheral.maximumWriteValueLength(for: type))
                let chunks = Self.chunks(data, maxLength: maxLength)
                if withoutResponse {
                    self.pendingChunks.append(contentsOf: chunks)
                    self.flushPending()
                } else {
                    for chunk in chunks { peripheral.writeValue(chunk, for: characteristic, type: .withResponse) }
                }
                done.resume()
            }
        }
    }

    /// Splits data into pieces no longer than `maxLength`.
    public static func chunks(_ data: Data, maxLength: Int) -> [Data] {
        guard maxLength > 0, !data.isEmpty else { return data.isEmpty ? [] : [data] }
        var result: [Data] = []
        var start = data.startIndex
        while start < data.endIndex {
            let end = data.index(start, offsetBy: maxLength, limitedBy: data.endIndex) ?? data.endIndex
            result.append(data.subdata(in: start..<end))
            start = end
        }
        return result
    }

    // MARK: Internals (on queue)

    private func connectIfPossible() {
        guard wantsConnection, central.state == .poweredOn else {
            if let message = BluetoothState(central.state).message { failOpen(message) }
            return
        }
        if let known = central.retrievePeripherals(withIdentifiers: [peripheralID]).first {
            connect(known)
        } else {
            // Not cached by iOS yet (first run after reinstall): scan until it shows up.
            central.scanForPeripherals(withServices: nil, options: nil)
        }
    }

    private func connect(_ p: CBPeripheral) {
        central.stopScan()
        peripheral = p
        p.delegate = self
        central.connect(p, options: nil)
    }

    private func flushPending() {
        guard let peripheral, let characteristic = writeCharacteristic else { return }
        while !pendingChunks.isEmpty, peripheral.canSendWriteWithoutResponse {
            peripheral.writeValue(pendingChunks.removeFirst(), for: characteristic, type: .withoutResponse)
        }
    }

    private func finishOpen() {
        guard let opening else { return }
        openTimer?.cancel()
        openTimer = nil
        self.opening = nil
        let (newStream, continuation) = AsyncStream<Data>.makeStream()
        stream = continuation
        opening.resume(returning: newStream)
    }

    private func failOpen(_ message: String) {
        openTimer?.cancel()
        openTimer = nil
        guard let opening else { return }
        self.opening = nil
        central.stopScan()
        opening.resume(throwing: TransportError.unavailable(message))
    }

    private func teardown() {
        stream?.finish()
        stream = nil
        writeCharacteristic = nil
        notifyCharacteristic = nil
        pendingChunks = []
    }
}

extension BLETransport: CBCentralManagerDelegate, CBPeripheralDelegate {
    public func centralManagerDidUpdateState(_ central: CBCentralManager) {
        if central.state == .poweredOn {
            connectIfPossible()
        } else {
            if let message = BluetoothState(central.state).message { failOpen(message) }
            if central.state == .poweredOff { teardown() }
        }
    }

    public func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                               advertisementData: [String: Any], rssi RSSI: NSNumber) {
        if peripheral.identifier == peripheralID { connect(peripheral) }
    }

    public func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        peripheral.discoverServices([OBDLinkBLE.service])
    }

    public func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        failOpen("Couldn't connect to the adapter: \(error?.localizedDescription ?? "unknown error")")
    }

    public func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        teardown()
        failOpen("The adapter disconnected while connecting.")
    }

    public func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard let service = peripheral.services?.first(where: { $0.uuid == OBDLinkBLE.service }) else {
            failOpen("This device doesn't have the OBDLink UART service (FFF0).")
            return
        }
        peripheral.discoverCharacteristics([OBDLinkBLE.notify, OBDLinkBLE.write], for: service)
    }

    public func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        let characteristics = service.characteristics ?? []
        writeCharacteristic = characteristics.first { $0.uuid == OBDLinkBLE.write }
        notifyCharacteristic = characteristics.first { $0.uuid == OBDLinkBLE.notify }
        guard let notify = notifyCharacteristic, writeCharacteristic != nil else {
            failOpen("The adapter is missing its data characteristics (FFF1/FFF2).")
            return
        }
        // Subscribing triggers the iOS pairing prompt the first time.
        peripheral.setNotifyValue(true, for: notify)
    }

    public func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        if let error {
            let ns = error as NSError
            let pairing = ns.domain == CBATTErrorDomain
                && (ns.code == CBATTError.insufficientAuthentication.rawValue || ns.code == CBATTError.insufficientEncryption.rawValue)
            failOpen(pairing
                ? "Pairing failed. Unplug the adapter, plug it back in, and pair within 5 minutes."
                : "Couldn't subscribe to adapter data: \(error.localizedDescription)")
            return
        }
        if characteristic.isNotifying { finishOpen() }
    }

    public func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard characteristic.uuid == OBDLinkBLE.notify, let value = characteristic.value else { return }
        stream?.yield(value)
    }

    public func peripheralIsReady(toSendWriteWithoutResponse peripheral: CBPeripheral) {
        flushPending()
    }
}

// MARK: - Scanner

/// Scans for adapters for the pairing screen. Callbacks arrive on the main queue.
public final class BLEAdapterScanner: NSObject, CBCentralManagerDelegate, @unchecked Sendable {
    public var onUpdate: (@MainActor ([DiscoveredAdapter]) -> Void)?
    public var onStateChange: (@MainActor (BluetoothState) -> Void)?

    private var central: CBCentralManager!
    private var found: [UUID: DiscoveredAdapter] = [:]
    private var wantsScan = false

    public override init() {
        super.init()
        central = CBCentralManager(delegate: self, queue: .main)
    }

    public func start() {
        wantsScan = true
        found = [:]
        if central.state == .poweredOn { scan() }
    }

    public func stop() {
        wantsScan = false
        central.stopScan()
    }

    private func scan() {
        // No service filter: the CX doesn't always advertise FFF0, so we match by name too.
        central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
    }

    public func centralManagerDidUpdateState(_ central: CBCentralManager) {
        let state = BluetoothState(central.state)
        MainActor.assumeIsolated { onStateChange?(state) }
        if central.state == .poweredOn, wantsScan { scan() }
    }

    public func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                               advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let name = peripheral.name ?? (advertisementData[CBAdvertisementDataLocalNameKey] as? String)
        let services = advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? []
        let looksLikeOBD = services.contains(OBDLinkBLE.service)
            || (name.map { $0.localizedCaseInsensitiveContains("obd") } ?? false)
        // Skip unnamed devices that don't advertise the service: there are dozens nearby.
        guard looksLikeOBD || name != nil else { return }
        found[peripheral.identifier] = DiscoveredAdapter(id: peripheral.identifier, name: name ?? "Unknown",
                                                         rssi: RSSI.intValue, looksLikeOBD: looksLikeOBD)
        let list = found.values.sorted { ($0.looksLikeOBD ? 0 : 1, -$0.rssi) < ($1.looksLikeOBD ? 0 : 1, -$1.rssi) }
        MainActor.assumeIsolated { onUpdate?(list) }
    }
}
#endif
