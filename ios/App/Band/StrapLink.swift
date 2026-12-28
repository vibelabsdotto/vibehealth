@preconcurrency import CoreBluetooth
import Foundation

nonisolated enum LinkEvent: Sendable {
    enum Power: Sendable { case on, off, denied, unsupported }
    case power(Power)
    case searching
    /// `shared` means another app on this iPhone already holds a connection.
    case found(id: UUID, name: String, shared: Bool)
    case connected(id: UUID, name: String)
    /// Characteristics are discovered and notifications requested.
    case ready
    case written(accepted: Bool)
    case frames([Frame])
    /// The largest piece the radio has delivered so far, in bytes.
    case packetSize(Int)
    case heartbeat(Heartbeat)
    case disconnected
}

/// The radio side of the strap. Real Bluetooth on the phone, a simulated strap everywhere else.
nonisolated protocol StrapLink: AnyObject, Sendable {
    var events: AsyncStream<LinkEvent> { get }
    /// Starts Bluetooth. Reconnects to a known strap or stays quiet until `search` is called.
    func start(known: UUID?)
    func search()
    func stopSearching()
    func connect(_ id: UUID)
    func write(_ frame: Frame)
    func setLiveHeartRate(_ enabled: Bool)
    func disconnect()
}

/// CoreBluetooth implementation. All state is confined to `queue`.
nonisolated final class BluetoothLink: NSObject, StrapLink, @unchecked Sendable {
    private enum ID {
        nonisolated(unsafe) static let service = CBUUID(string: "61080001-8D6D-82B8-614A-1C8CB0F8DCC6")
        nonisolated(unsafe) static let write = CBUUID(string: "61080002-8D6D-82B8-614A-1C8CB0F8DCC6")
        nonisolated(unsafe) static let notify = ["61080003", "61080004", "61080005"].map { CBUUID(string: "\($0)-8D6D-82B8-614A-1C8CB0F8DCC6") }
        nonisolated(unsafe) static let heartRateService = CBUUID(string: "180D")
        nonisolated(unsafe) static let heartRate = CBUUID(string: "2A37")
    }

    let events: AsyncStream<LinkEvent>
    private let output: AsyncStream<LinkEvent>.Continuation
    private let queue = DispatchQueue(label: "to.vibelabs.vibehealth.bluetooth", qos: .userInitiated)
    private var central: CBCentralManager?
    private var strap: CBPeripheral?
    private var seen: [UUID: CBPeripheral] = [:]
    private var known: UUID?
    private var isSearching = false
    private var wantsHeartRate = true
    private var writer: CBCharacteristic?
    private var heartRate: CBCharacteristic?
    private var reassemblers: [CBUUID: Reassembler] = [:]
    private var largestPacket = 0

    override init() {
        (events, output) = AsyncStream.makeStream()
        super.init()
    }

    func start(known: UUID?) {
        queue.async { [self] in
            self.known = known
            guard central == nil else { return resume() }
            central = CBCentralManager(delegate: self, queue: queue, options: [
                CBCentralManagerOptionRestoreIdentifierKey: "to.vibelabs.vibehealth.central",
                CBCentralManagerOptionShowPowerAlertKey: false,
            ])
        }
    }

    func search() {
        queue.async { [self] in
            isSearching = true
            resume()
        }
    }

    func stopSearching() {
        queue.async { [self] in
            isSearching = false
            central?.stopScan()
        }
    }

    func connect(_ id: UUID) {
        queue.async { [self] in
            guard let central, central.state == .poweredOn else { return }
            guard let peripheral = seen[id] ?? central.retrievePeripherals(withIdentifiers: [id]).first else { return }
            known = id
            isSearching = false
            central.stopScan()
            attach(peripheral)
        }
    }

    func write(_ frame: Frame) {
        queue.async { [self] in
            guard let strap, let writer, strap.state == .connected else { return }
            strap.writeValue(Data(frame.bytes), for: writer, type: .withResponse)
        }
    }

    func setLiveHeartRate(_ enabled: Bool) {
        queue.async { [self] in
            wantsHeartRate = enabled
            guard let strap, let heartRate, strap.state == .connected, heartRate.isNotifying != enabled else { return }
            strap.setNotifyValue(enabled, for: heartRate)
        }
    }

    func disconnect() {
        queue.async { [self] in
            known = nil
            isSearching = false
            central?.stopScan()
            if let strap { central?.cancelPeripheralConnection(strap) }
            strap = nil
            seen.removeAll()
        }
    }

    // MARK: Queue-confined

    private func resume() {
        guard let central, central.state == .poweredOn else { return }
        if let known, let peripheral = central.retrievePeripherals(withIdentifiers: [known]).first {
            attach(peripheral)
        } else if isSearching {
            output.yield(.searching)
            // A strap that is already connected to this iPhone does not advertise.
            for peripheral in central.retrieveConnectedPeripherals(withServices: [ID.service]) {
                seen[peripheral.identifier] = peripheral
                output.yield(.found(id: peripheral.identifier, name: peripheral.name ?? "WHOOP", shared: true))
            }
            central.scanForPeripherals(withServices: [ID.service])
        }
    }

    /// Connection requests never time out, so this also covers coming back into range days later.
    private func attach(_ peripheral: CBPeripheral) {
        strap = peripheral
        peripheral.delegate = self
        if peripheral.state == .connected { didConnect(peripheral) } else { central?.connect(peripheral) }
    }

    private func didConnect(_ peripheral: CBPeripheral) {
        reassemblers.removeAll()
        writer = nil
        heartRate = nil
        output.yield(.connected(id: peripheral.identifier, name: peripheral.name ?? "WHOOP"))
        peripheral.discoverServices([ID.service, ID.heartRateService])
    }
}

extension BluetoothLink: CBCentralManagerDelegate, CBPeripheralDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn:
            output.yield(.power(.on))
            resume()
        case .unauthorized: output.yield(.power(.denied))
        case .unsupported: output.yield(.power(.unsupported))
        case .poweredOff:
            output.yield(.power(.off))
        default: break
        }
    }

    func centralManager(_ central: CBCentralManager, willRestoreState state: [String: Any]) {
        let restored = state[CBCentralManagerRestoredStatePeripheralsKey] as? [CBPeripheral]
        if let peripheral = restored?.first(where: { $0.identifier == known }) ?? restored?.first {
            strap = peripheral
            peripheral.delegate = self
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral, advertisementData: [String: Any], rssi: NSNumber) {
        guard seen[peripheral.identifier] == nil else { return }
        seen[peripheral.identifier] = peripheral
        let name = advertisementData[CBAdvertisementDataLocalNameKey] as? String ?? peripheral.name ?? "WHOOP"
        output.yield(.found(id: peripheral.identifier, name: name, shared: false))
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) { didConnect(peripheral) }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        output.yield(.disconnected)
        guard peripheral.identifier == known else { return }
        queue.asyncAfter(deadline: .now() + 5) { [self] in resume() }
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        output.yield(.disconnected)
        if peripheral.identifier == known { central.connect(peripheral) }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        for service in peripheral.services ?? [] {
            peripheral.discoverCharacteristics(service.uuid == ID.service ? [ID.write] + ID.notify : [ID.heartRate], for: service)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        for characteristic in service.characteristics ?? [] {
            switch characteristic.uuid {
            case ID.write: writer = characteristic
            case ID.heartRate:
                heartRate = characteristic
                if wantsHeartRate { peripheral.setNotifyValue(true, for: characteristic) }
            default: peripheral.setNotifyValue(true, for: characteristic)
            }
        }
        if service.uuid == ID.service, writer != nil { output.yield(.ready) }
    }

    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        if error == nil {
            // Subscribing can be refused until the bond exists, so ask again once a write went through.
            for other in characteristic.service?.characteristics ?? [] where ID.notify.contains(other.uuid) && !other.isNotifying {
                peripheral.setNotifyValue(true, for: other)
            }
        }
        output.yield(.written(accepted: error == nil))
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard let value = characteristic.value else { return }
        if characteristic.uuid == ID.heartRate {
            if let beat = Heartbeat(measurement: value) { output.yield(.heartbeat(beat)) }
        } else {
            if value.count > largestPacket {
                largestPacket = value.count
                output.yield(.packetSize(largestPacket))
            }
            let frames = reassemblers[characteristic.uuid, default: Reassembler()].feed(value)
            if !frames.isEmpty { output.yield(.frames(frames)) }
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didModifyServices invalidatedServices: [CBService]) {
        didConnect(peripheral)
    }
}
