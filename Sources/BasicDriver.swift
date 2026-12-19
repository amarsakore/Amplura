import Foundation
import IOBluetooth

/// Any earbuds or headphones without a driver of their own. They get what works the same for every
/// brand: battery, the Mac's sound output, and handing them to the phone and back.
///
/// They count as connected once macOS has them. Those with Google Fast Pair also have a channel
/// that reports their battery, with the case and charging; the rest show what they told macOS.
final class BasicDriver: BudsDriver {
    /// Headsets and headphones by their Bluetooth device class, which leaves out speakers and cars.
    override class func recognises(_ device: IOBluetoothDevice) -> Bool {
        device.deviceClassMajor == BluetoothDeviceClassMajor(kBluetoothDeviceClassMajorAudio)
            && [kBluetoothDeviceClassMinorAudioHeadset, kBluetoothDeviceClassMinorAudioHeadphones]
                .contains { device.deviceClassMinor == BluetoothDeviceClassMinor($0) }
    }

    override class var needsChannel: Bool { false }
    override class var singleMeansOnePiece: Bool { false }

    override class func controlChannels(on device: IOBluetoothDevice) -> [BluetoothRFCOMMChannelID] {
        var id: BluetoothRFCOMMChannelID = 0
        guard let record = device.getServiceRecord(for: FastPair.service),
              record.getRFCOMMChannelID(&id) == kIOReturnSuccess else { return [] }
        return [id]
    }

    private var parser = FastPair.Parser()
    /// What the buds last sent over the Fast Pair channel, while it's open.
    private var sent: BatteryLevels?
    /// Counts opened links, so a delayed read from an earlier link is dropped.
    private var linkNumber = 0

    override func linkOpened() {
        linkNumber += 1
        let number = linkNumber
        showBattery()
        // Buds tell macOS their level a few seconds after they connect.
        for delay in [2.0, 5, 10] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self, self.linkNumber == number, self.link.isConnected else { return }
                self.showBattery()
            }
        }
    }

    override func linkClosed() {
        linkNumber += 1
        parser = FastPair.Parser()
        sent = nil
    }

    override func refresh() { showBattery() }

    override func received(_ bytes: [UInt8]) {
        for message in parser.feed(bytes) {
            guard let levels = FastPair.battery(in: message) else { continue }
            sent = levels
            showBattery()
        }
    }

    /// The buds' own report wins: it's live and says whether they're charging.
    private func showBattery() {
        let levels = sent.flatMap { $0.isEmpty ? nil : $0 } ?? link.macBattery ?? BatteryLevels()
        var new = state
        new.left = levels.left
        new.right = levels.right
        new.single = levels.single
        new.caseBattery = levels.caseBattery
        state = new
        if levels.caseBattery != nil { link.driverRead(.caseBattery) }
    }
}

/// The battery part of Google Fast Pair's message stream, an RFCOMM service most Android earbuds
/// have. The app only listens: the buds send their battery when the stream opens and when it changes.
/// https://developers.google.com/nearby/fast-pair/specifications/extensions/messagestream
enum FastPair {
    static let service = IOBluetoothSDPUUID(bytes: [
        0xDF, 0x21, 0xFE, 0x2C, 0x25, 0x15, 0x4F, 0xDB, 0x88, 0x86, 0xF1, 0x2C, 0x4D, 0x67, 0x92, 0x7C,
    ] as [UInt8], length: 16)

    struct Message: Equatable {
        var group: UInt8
        var code: UInt8
        var data: [UInt8]
    }

    /// Splits the stream into messages: group, code, length (two bytes, big endian), data.
    struct Parser {
        private var buffer: [UInt8] = []
        /// Far longer than any message in the specification, so a longer one means the stream is
        /// out of step. It has no start marker to find again, so what has arrived is dropped.
        private static let longest = 1024

        mutating func feed(_ bytes: [UInt8]) -> [Message] {
            buffer += bytes
            var messages: [Message] = []
            while buffer.count >= 4 {
                let length = Int(buffer[2]) << 8 | Int(buffer[3])
                guard length <= Self.longest else { buffer = []; break }
                guard buffer.count >= 4 + length else { break }
                messages.append(Message(group: buffer[0], code: buffer[1], data: Array(buffer[4..<(4 + length)])))
                buffer.removeFirst(4 + length)
            }
            return messages
        }
    }

    /// Device information (03), battery updated (03): left, right and case, or a single level.
    static func battery(in message: Message) -> BatteryLevels? {
        guard message.group == 0x03, message.code == 0x03 else { return nil }
        let levels = message.data.map(level)
        switch levels.count {
        case 1: return BatteryLevels(single: levels[0])
        case 3: return BatteryLevels(left: levels[0], right: levels[1], caseBattery: levels[2])
        default: return nil
        }
    }

    /// The top bit means charging; the rest is the percentage, with 7F for unknown.
    private static func level(_ byte: UInt8) -> BudsState.Battery? {
        let percent = Int(byte & 0x7F)
        return percent <= 100 ? BudsState.Battery(level: percent, charging: byte & 0x80 != 0) : nil
    }
}
