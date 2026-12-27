import CapCore
import CoreBluetooth
import Foundation

enum LinkEvent {
    case searching(until: Date)
    case ready                 // connected and listening
    case data(Data)
    case disconnected
    case failed(String)
    case note(String)          // diagnostics only
}

/// Moves bytes to and from a cap. Knows nothing about sessions.
protocol CapLink: AnyObject {
    var onEvent: ((LinkEvent) -> Void)? { get set }
    func open()
    func close()
    func write(_ data: Data)
}

final class BluetoothLink: NSObject, CapLink, CBCentralManagerDelegate, CBPeripheralDelegate {
    var onEvent: ((LinkEvent) -> Void)?
    private var central: CBCentralManager?
    private var peripheral: CBPeripheral?
    private var characteristic: CBCharacteristic?
    private var wanted = false
    private var heardEarly: [Data] = []
    private var giveUp: DispatchWorkItem?
    private let service = CBUUID(string: CapProtocol.serviceUUID)
    private let channel = CBUUID(string: CapProtocol.characteristicUUID)

    func open() {
        wanted = true
        if let central { if central.state == .poweredOn { find() } else { reportState(central) } }
        else { central = CBCentralManager(delegate: self, queue: .main) }   // asks permission the first time
    }

    func close() {
        wanted = false
        giveUp?.cancel()
        guard let central, central.state == .poweredOn else { return }
        central.stopScan()
        if let peripheral { central.cancelPeripheralConnection(peripheral) }
    }

    func write(_ data: Data) {
        guard let peripheral, let characteristic else { return }
        // Same choice Android makes by default, so the cap sees what it sees from Revian's app.
        let type: CBCharacteristicWriteType =
            characteristic.properties.contains(.writeWithoutResponse) ? .withoutResponse : .withResponse
        peripheral.writeValue(data, for: characteristic, type: type)
    }

    private func find() {
        characteristic = nil
        heardEarly = []
        if let known = central?.retrieveConnectedPeripherals(withServices: [service]).first {
            onEvent?(.note("Cap is already connected to this device"))
            connect(known)
        } else {
            onEvent?(.note("Scanning"))
            central?.scanForPeripherals(withServices: [service])
        }
        onEvent?(.searching(until: Date().addingTimeInterval(20)))
        fail(after: 20, "Couldn't find the cap. Put it on your head, or charge it if nothing happens, and make sure Revian's app is closed on both phones.")
    }

    private func connect(_ p: CBPeripheral) {
        central?.stopScan()
        peripheral = p
        p.delegate = self
        central?.connect(p)
    }

    private func fail(after seconds: Double, _ message: String) {
        giveUp?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.wanted, self.characteristic == nil else { return }
            self.close()
            self.onEvent?(.failed(message))
        }
        giveUp = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    private func reportState(_ c: CBCentralManager) {
        switch c.state {
        case .poweredOff: wanted = false; onEvent?(.failed("Bluetooth is off. Turn it on, then tap Start."))
        case .unauthorized: wanted = false; onEvent?(.failed("Cap Ten isn't allowed to use Bluetooth. Turn it on in Settings under Privacy & Security, Bluetooth."))
        case .unsupported: wanted = false; onEvent?(.failed("This device doesn't support Bluetooth LE."))
        default: break
        }
    }

    func centralManagerDidUpdateState(_ c: CBCentralManager) {
        onEvent?(.note("Bluetooth state \(c.state.rawValue), permission \(CBManager.authorization.rawValue)"))
        // While the permission question is still on screen, keep waiting for the answer.
        guard wanted, CBManager.authorization != .notDetermined else { return }
        if c.state == .poweredOn { find() } else { reportState(c) }
    }

    func centralManager(_ c: CBCentralManager, didDiscover p: CBPeripheral, advertisementData: [String: Any], rssi: NSNumber) {
        guard peripheral == nil || peripheral?.state == .disconnected else { return }
        onEvent?(.note("Found \(p.name ?? "unnamed cap"), signal \(rssi)"))
        connect(p)
    }

    func centralManager(_ c: CBCentralManager, didConnect p: CBPeripheral) { p.discoverServices([service]) }

    func centralManager(_ c: CBCentralManager, didFailToConnect p: CBPeripheral, error: Error?) { ended(error) }
    func centralManager(_ c: CBCentralManager, didDisconnectPeripheral p: CBPeripheral, error: Error?) { ended(error) }

    private func ended(_ error: Error?) {
        if let error { onEvent?(.note("Link ended: \(error.localizedDescription)")) }
        giveUp?.cancel()
        characteristic = nil
        peripheral = nil
        wanted = false
        onEvent?(.disconnected)
    }

    func peripheral(_ p: CBPeripheral, didDiscoverServices error: Error?) {
        guard let s = p.services?.first(where: { $0.uuid == service }) else { return }
        p.discoverCharacteristics(nil, for: s)
    }

    func peripheral(_ p: CBPeripheral, didDiscoverCharacteristicsFor s: CBService, error: Error?) {
        for c in s.characteristics ?? [] {
            onEvent?(.note("Characteristic \(c.uuid) properties \(c.properties.rawValue)"))
        }
        guard let c = s.characteristics?.first(where: { $0.uuid == channel }) else { return }
        p.setNotifyValue(true, for: c)
    }

    func peripheral(_ p: CBPeripheral, didUpdateNotificationStateFor c: CBCharacteristic, error: Error?) {
        if let error { onEvent?(.note("Subscribe failed: \(error.localizedDescription)")); return }
        guard c.uuid == channel, c.isNotifying, characteristic == nil else { return }
        characteristic = c
        giveUp?.cancel()
        onEvent?(.ready)
        let early = heardEarly
        heardEarly = []
        early.forEach { onEvent?(.data($0)) }
    }

    func peripheral(_ p: CBPeripheral, didUpdateValueFor c: CBCharacteristic, error: Error?) {
        guard let value = c.value else { return }
        // The cap sends its login challenge the moment we subscribe, possibly before we're told
        // the subscription worked. Keep it, because the cap hangs up if it goes unanswered.
        if characteristic == nil { heardEarly.append(value) } else { onEvent?(.data(value)) }
    }

    func peripheral(_ p: CBPeripheral, didWriteValueFor c: CBCharacteristic, error: Error?) {
        if let error { onEvent?(.note("Write failed: \(error.localizedDescription)")) }
    }
}

/// Runs the app against the simulated cap: launch with `-demo YES`, optionally `-demoSpeed 20`.
final class DemoLink: CapLink {
    var onEvent: ((LinkEvent) -> Void)?
    let cap = SimulatedCap(storedRecord: "2601010700")   // starts with someone else's record stuck on it
    private var isOpen = false

    init(speed: Int) {
        Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.cap.advance(speed).forEach(self.deliver)
        }
    }
    func open() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            self.isOpen = true
            self.onEvent?(.ready)
            self.cap.connect().forEach(self.deliver)
        }
    }
    func close() {
        guard isOpen else { return }
        isOpen = false
        cap.disconnect()
        DispatchQueue.main.async { self.onEvent?(.disconnected) }
    }
    func write(_ data: Data) { cap.write(data).forEach(deliver) }
    private func deliver(_ d: Data) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { if self.isOpen { self.onEvent?(.data(d)) } }
    }
}
