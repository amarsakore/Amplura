import Foundation
import IOBluetooth

/// Sennheiser MOMENTUM 4, MOMENTUM True Wireless 4, ACCENTUM and HDB 630. Protocol facts from
/// Gadgetbridge, momentumctl and sennheiser-desktop-client.
final class SennheiserDriver: GaiaDriver {
    private enum Command {
        static let register: UInt16 = 0x0007, firmware: UInt16 = 0x1201
        static let charging: UInt16 = 0x0602, battery: UInt16 = 0x0603
        static let setANC: UInt16 = 0x1A04, anc: UInt16 = 0x1A05
        static let setTransparency: UInt16 = 0x1804, transparency: UInt16 = 0x1805
        static let setSmartPause: UInt16 = 0x080C, smartPause: UInt16 = 0x080D
        static let setBassBoost: UInt16 = 0x1008, bassBoost: UInt16 = 0x1009
        static let setBand: UInt16 = 0x1001, band: UInt16 = 0x1002
    }

    override class var services: [String] { ["a2129ff3-081b-4c45-8afe-469d9c4842ec"] }
    override class var names: [String] { ["momentum 4", "momentum tw 4", "momentum true wireless 4", "accentum", "hdb 630"] }

    // No fallback channels: opening the wrong one can switch these headphones off.

    override class var version: UInt8 { 3 }
    override class var vendor: UInt16 { 0x0495 }
    override class func sort(_ command: UInt16, _ payload: [UInt8]) -> Incoming? { sortNewer(command, payload) }

    override class var reads: [(command: UInt16, payload: [UInt8])] {
        // Ask to be told about battery, noise cancelling, transparency, the sound settings and the EQ.
        [(Command.firmware, [])] + [3, 13, 12, 11, 8].map { (Command.register, [$0]) }
            + [Command.battery, Command.charging, Command.anc, Command.transparency, Command.smartPause, Command.bassBoost].map { ($0, []) }
            + (0..<5).map { (Command.band, [$0]) }
    }

    override func refresh() { send(Command.battery) }

    override func closed() {
        super.closed()
        levels = []
        isCancelling = nil
        isTransparent = nil
        gains = [:]
        charging = []
    }

    // MARK: Reading

    private var levels: [UInt8] = []
    private var charging: [UInt8] = []
    private var isCancelling: Bool?
    private var isTransparent: Bool?
    private var gains: [UInt8: Int] = [:]

    override func read(_ command: UInt16, _ p: [UInt8], request: [UInt8]?) {
        guard let first = p.first else { return }
        switch command {
        case Command.firmware:
            guard p.count >= 6 else { return }
            state.firmware = stride(from: 0, to: 6, by: 2).map { String(UInt16(high: p[$0], low: p[$0 + 1])) }.joined(separator: ".")
        case Command.battery:
            levels = p
            showBattery()
        case Command.charging:
            charging = p
            showBattery()
        case Command.anc:
            isCancelling = first != 0
            showMode()
        case Command.transparency:
            isTransparent = first != 0
            showMode()
        case Command.smartPause: state.switches[.wearDetection] = first != 0
        case Command.bassBoost: state.switches[.bassBoost] = first != 0
        case Command.band:
            // An answer has the band that was asked for, a report all five.
            if let band = request?.first {
                gains[band] = Int(Int8(bitPattern: first))
            } else if p.count == 5 {
                for (band, gain) in p.enumerated() { gains[UInt8(band)] = Int(Int8(bitPattern: gain)) }
            }
            let known = (0..<5).compactMap { gains[$0] }
            guard known.count == 5 else { return }
            if customSlot == nil { customSlot = (UInt8(Self.gainPresets.count), [50, 250, 800, 3000, 8000], -6...6) }
            showGains(known)
        default: break
        }
    }

    private func showBattery() {
        func battery(_ index: Int) -> BudsState.Battery? {
            levels.at(index).flatMap { .init(percent: $0, charging: charging.at(index).map { $0 == 1 || $0 == 2 } ?? false) }
        }
        var new = state
        if levels.count >= 2 {
            // A bud that's switched off reports 0.
            new.left = levels[0] == 0 ? nil : battery(0)
            new.right = levels[1] == 0 ? nil : battery(1)
            new.caseBattery = battery(2)
        } else {
            new.single = battery(0)
        }
        state = new
        if new.caseBattery != nil { link.driverRead(.caseBattery) }
    }

    // MARK: Noise control

    override var noiseModes: [NoiseMode] { NoiseMode.allCases }

    /// Noise cancelling and transparency are switches of their own; transparency is heard over it.
    private func showMode() {
        guard let isCancelling, let isTransparent else { return }
        state.mode = isTransparent ? .transparency : isCancelling ? .anc : .off
        link.driverRead(.noise)
    }

    override func setNoise(_ mode: NoiseMode, level: ANCLevel?) -> Bool {
        guard state.mode != nil else { return false }
        state.mode = mode
        isTransparent = mode == .transparency
        send(Command.setTransparency, [mode == .transparency ? 1 : 0])
        // Transparency works with noise cancelling on or off, so that stays as it is.
        if mode != .transparency {
            isCancelling = mode == .anc
            send(Command.setANC, [mode == .anc ? 1 : 0])
        }
        return true
    }

    // MARK: Equalizer and switches

    override class var gainUnits: [Int] { [10, 10, 10, 10, 10] }
    override class var gainPresets: [(name: String, gains: [Int])] {
        [("Neutral", [0, 0, 0, 0, 0]), ("Rock", [-25, 5, 25, -5, -35]), ("Pop", [0, -25, 0, 25, -10]),
         ("Dance", [30, -10, -20, 0, 10]), ("Hip-hop", [25, 15, -15, -15, -15]), ("Classical", [-35, -15, 0, 15, 5]),
         ("Movie", [-30, -10, 0, 10, -40]), ("Jazz", [-40, 0, 10, 30, -10])]
    }

    override func writeGains(_ new: [Int]) {
        for (band, gain) in new.enumerated() {
            gains[UInt8(band)] = gain
            send(Command.setBand, [UInt8(band), UInt8(bitPattern: Int8(clamping: gain))])
        }
    }

    override func setSwitch(_ setting: BudsSwitch, _ on: Bool) {
        guard state.switches[setting] != nil else { return }
        state.switches[setting] = on
        switch setting {
        case .wearDetection: send(Command.setSmartPause, [on ? 1 : 0])
        case .bassBoost: send(Command.setBassBoost, [on ? 1 : 0])
        default: break
        }
    }
}

/// Sennheiser MOMENTUM 3 Wireless, the headphones before GAIA. They have no "off": the choice is
/// between noise cancelling and transparency. Protocol facts from Gadgetbridge.
///
/// Frame: EB FE, version, type, 0, length, checksum, group, command (2 bytes each, little endian),
/// data, 2A. A 2A or 3F inside is sent as 3F 2F or 3F 3F.
final class Momentum3Driver: BrandDriver {
    private enum Group { static let system: UInt8 = 0x01, battery: UInt8 = 0x12, noise: UInt8 = 0x17 }
    private enum Noise { static let reported: UInt8 = 0x0E, state: UInt8 = 0x10, toggleTransparency: UInt8 = 0x11 }

    override class var services: [String] { ["1ddce62a-ecb1-4455-8153-0743c87aec9f"] }
    override class var names: [String] { ["momentum 3"] }

    private var buffer: [UInt8] = []
    private var overflowed = false
    private var isFirst = true
    private lazy var queue = RequestQueue<(group: UInt8, command: UInt8)>(timeout: 2) { [weak self] request in
        guard let self else { return }
        // The first frame of a link starts with an extra end byte, to clear what came before.
        self.link.write((self.isFirst ? [0x2A] : []) + Self.frame(request.group, request.command))
        self.isFirst = false
    }

    static func frame(_ group: UInt8, _ command: UInt8, _ data: [UInt8] = []) -> [UInt8] {
        let payload = [group, 0, command, 0] + data
        let raw = [0xEB, 0xFE, 1, 0, 1, 0, 0, 0, UInt8(payload.count), 0, checksum(payload), 0] + payload
        return raw.flatMap { $0 == 0x2A ? [0x3F, 0x2F] : $0 == 0x3F ? [0x3F, 0x3F] : [$0] } + [0x2A]
    }

    /// CRC-8 with polynomial 07, starting from FF.
    private static func checksum(_ bytes: [UInt8]) -> UInt8 {
        bytes.reduce(0xFF) { crc, byte in
            (0..<8).reduce(crc ^ byte) { value, _ in value & 0x80 != 0 ? value << 1 ^ 0x07 : value << 1 }
        }
    }

    override func opened() {
        isFirst = true
        queue.add((Group.system, 0x16))
        queue.add((Group.battery, 0x03))
        queue.add((Group.noise, Noise.state))
    }

    override func closed() {
        buffer = []
        overflowed = false
        queue.clear()
    }

    override func refresh() { queue.add((Group.battery, 0x03)) }

    override func received(_ bytes: [UInt8]) {
        for byte in bytes {
            guard byte == 0x2A else {
                if buffer.count < 1024 { buffer.append(byte) } else { overflowed = true }
                continue
            }
            if overflowed { buffer = []; overflowed = false; continue }
            var frame: [UInt8] = []
            var escaped = false
            for byte in buffer {
                if escaped {
                    frame.append(byte == 0x2F ? 0x2A : byte)
                    escaped = false
                } else if byte == 0x3F {
                    escaped = true
                } else {
                    frame.append(byte)
                }
            }
            buffer = []
            handle(frame)
        }
    }

    private func handle(_ frame: [UInt8]) {
        guard frame.count >= 16, frame[0] == 0xEB, frame[1] == 0xFE,
              frame.count == 12 + Int(UInt16(high: frame[9], low: frame[8])) else { return }
        let payload = Array(frame[12...]), data = Array(frame[16...])
        guard Self.checksum(payload) == frame[10] else { return }
        let (group, command) = (payload[0], payload[2])
        switch (group, command) {
        case (Group.battery, 0x03): if let level = data.first { state.single = .init(percent: level) }
        case (Group.noise, Noise.state), (Group.noise, Noise.reported):
            guard let mode = data.first.flatMap({ [1: NoiseMode.anc, 2: .transparency][$0] }) else { break }
            state.mode = mode
            link.driverRead(.noise)
        default: break
        }
        // 0110 marks a report, anything else answers a request.
        if !(frame[4] == 0x10 && frame[5] == 0x01), let current = queue.current, current == (group, command) { queue.answered() }
    }

    override var noiseModes: [NoiseMode] { [.transparency, .anc] }

    override func setNoise(_ mode: NoiseMode, level: ANCLevel?) -> Bool {
        guard let current = state.mode, mode != .off else { return false }
        if mode != current {
            state.mode = mode
            queue.add((Group.noise, Noise.toggleTransparency))
            queue.add((Group.noise, Noise.state))
        }
        return true
    }
}
