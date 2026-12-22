import CoreBluetooth
import Foundation

/// The Bluetooth LE service some buds take commands on instead of RFCOMM.
struct LowEnergyService {
    var service: String
    var write: String
    var notify: String
}

/// A link to the Bluetooth LE side of buds that are connected for audio. macOS doesn't say which LE
/// device belongs to which buds, so they're found by name, then checked for the service.
final class LowEnergyLink: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    var onOpen: () -> Void = {}
    /// The link closed, or couldn't be opened.
    var onClose: (String) -> Void = { _ in }
    var onData: ([UInt8]) -> Void = { _ in }

    /// How long finding and connecting the buds may take.
    private static let timeout: TimeInterval = 7

    private let ids: (service: CBUUID, write: CBUUID, notify: CBUUID)
    private let name: String
    private var central: CBCentralManager?
    private var peripheral: CBPeripheral?
    private var output: CBCharacteristic?
    private var isOpen = false
    private var timer: Timer?
    /// The strongest match so far. Another pair of the same model may be nearby, so the app listens
    /// for a moment before it picks one.
    private var best: (peripheral: CBPeripheral, signal: Int)?

    init(_ service: LowEnergyService, name: String) {
        ids = (CBUUID(string: service.service), CBUUID(string: service.write), CBUUID(string: service.notify))
        self.name = Self.plain(name)
    }

    func open() {
        timer = Timer.common(Self.timeout, repeats: false) { [weak self] in self?.fail("not found") }
        central = CBCentralManager(delegate: self, queue: .main)
    }

    func close() {
        onOpen = {}
        onData = { _ in }
        onClose = { _ in }
        stop()
    }

    func write(_ bytes: [UInt8]) {
        guard isOpen, let peripheral, let output else { return }
        let type: CBCharacteristicWriteType = output.properties.contains(.writeWithoutResponse) ? .withoutResponse : .withResponse
        peripheral.writeValue(Data(bytes), for: output, type: type)
    }

    private func stop() {
        timer?.invalidate()
        timer = nil
        isOpen = false
        if let central, central.state == .poweredOn {
            central.stopScan()
            if let peripheral { central.cancelPeripheralConnection(peripheral) }
        }
        peripheral?.delegate = nil
        central?.delegate = nil
        central = nil
        peripheral = nil
        output = nil
    }

    private func fail(_ reason: String) {
        let report = onClose
        stop()
        report(reason)
    }

    /// Names with only letters and digits, without the "LE" some buds add to this side's name.
    private static func plain(_ name: String) -> String {
        var text = name.lowercased()
        if text.hasPrefix("le_") || text.hasPrefix("le-") { text.removeFirst(3) }
        for ending in ["_ble", "-ble", " ble", "_le", "-le"] where text.hasSuffix(ending) { text.removeLast(ending.count) }
        return text.filter { $0.isLetter || $0.isNumber }
    }

    private func connect(_ found: CBPeripheral) {
        guard let central, peripheral == nil else { return }
        central.stopScan()
        peripheral = found
        found.delegate = self
        central.connect(found)
    }

    // MARK: CBCentralManagerDelegate

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        guard central.state == .poweredOn else {
            // When macOS restarts Bluetooth, a connection there was is gone.
            if [.poweredOff, .unauthorized, .unsupported].contains(central.state) || central.state == .resetting && peripheral != nil {
                fail("Bluetooth LE isn't available")
            }
            return
        }
        if !name.isEmpty, let here = central.retrieveConnectedPeripherals(withServices: [ids.service])
            .first(where: { Self.plain($0.name ?? "") == name }) {
            connect(here)
        } else {
            central.scanForPeripherals(withServices: nil)
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover found: CBPeripheral, advertisementData: [String: Any],
                        rssi: NSNumber) {
        let names = [found.name, advertisementData[CBAdvertisementDataLocalNameKey] as? String]
        guard !name.isEmpty, names.contains(where: { $0.map(Self.plain) == name }) else { return }
        let signal = rssi.intValue == 127 ? -128 : rssi.intValue  // 127 means no reading
        if best == nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                guard let self, let best = self.best else { return }
                self.connect(best.peripheral)
            }
        }
        if signal > best?.signal ?? -129 { best = (found, signal) }
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        peripheral.discoverServices([ids.service])
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        fail("couldn't connect")
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        fail("disconnected")
    }

    // MARK: CBPeripheralDelegate

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard let service = peripheral.services?.first(where: { $0.uuid == ids.service }) else {
            return fail("no control service")
        }
        peripheral.discoverCharacteristics([ids.write, ids.notify], for: service)
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard let output = service.characteristics?.first(where: { $0.uuid == ids.write }),
              let input = service.characteristics?.first(where: { $0.uuid == ids.notify }) else {
            return fail("no control service")
        }
        self.output = output
        peripheral.setNotifyValue(true, for: input)
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        if isOpen, characteristic.isNotifying { return }  // told again; the link is fine
        guard characteristic.isNotifying, !isOpen else { return fail("no answers from the control service") }
        timer?.invalidate()
        timer = nil
        isOpen = true
        onOpen()
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard error == nil, characteristic.uuid == ids.notify, let value = characteristic.value else { return }
        onData([UInt8](value))
    }
}
