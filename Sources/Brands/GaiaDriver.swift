import Foundation

/// GAIA, the framing Qualcomm gives the makers of earbuds on its chips. The frames are the same for
/// every brand; the commands inside are the brand's own.
///
/// Frame: FF, version, flags, length of the payload, vendor, command (2 bytes each, big endian), payload.
enum GAIA {
    struct Message: Equatable {
        var vendor: UInt16
        var command: UInt16
        var payload: [UInt8]
    }

    static func frame(version: UInt8, vendor: UInt16, command: UInt16, payload: [UInt8]) -> [UInt8] {
        [0xFF, version, 0, UInt8(payload.count), vendor.high, vendor.low, command.high, command.low] + payload
    }

    struct Parser {
        private var buffer: [UInt8] = []

        mutating func feed(_ bytes: [UInt8]) -> [Message] {
            buffer += bytes
            var messages: [Message] = []
            while let start = buffer.firstIndex(of: 0xFF) {
                buffer.removeFirst(start)
                guard buffer.count >= 4 else { return messages }
                // Flag 1: an XOR of the frame follows it. Flag 2: the length has two bytes.
                let flags = buffer[2], long = flags & 2 != 0, checksum = flags & 1 != 0
                guard (1...4).contains(buffer[1]), flags <= 3 else { buffer.removeFirst(); continue }
                let length = long ? Int(UInt16(high: buffer[3], low: buffer.at(4) ?? 0)) : Int(buffer[3])
                guard length <= 1024 else { buffer.removeFirst(); continue }
                let header = long ? 9 : 8
                guard let frame = buffer.slice(0, header + length + (checksum ? 1 : 0)) else { return messages }
                if checksum, frame.reduce(0, ^) != 0 { buffer.removeFirst(); continue }
                buffer.removeFirst(frame.count)
                messages.append(Message(vendor: UInt16(high: frame[header - 4], low: frame[header - 3]),
                                        command: UInt16(high: frame[header - 2], low: frame[header - 1]),
                                        payload: Array(frame[header..<(header + length)])))
            }
            buffer = []
            return messages
        }
    }
}

/// Sends GAIA commands one at a time and sorts out the answers.
class GaiaDriver: BrandDriver {
    class var version: UInt8 { 4 }
    class var vendor: UInt16 { 0x000A }
    /// What to read on connecting.
    class var reads: [(command: UInt16, payload: [UInt8])] { [] }

    private var parser = GAIA.Parser()
    private lazy var queue = RequestQueue<(command: UInt16, payload: [UInt8])>(timeout: 2) { [weak self] request in
        guard let self else { return }
        self.link.write(GAIA.frame(version: Self.version, vendor: Self.vendor, command: request.command, payload: request.payload))
    }

    override func opened() { for read in Self.reads { send(read.command, read.payload) } }

    override func closed() {
        parser = GAIA.Parser()
        queue.clear()
        if state.findingBuds { state.findingBuds = false }
    }

    final func send(_ command: UInt16, _ payload: [UInt8] = []) { queue.add((command, payload)) }

    /// The answer to a command, or (with no request) something the buds report on their own.
    func read(_ command: UInt16, _ payload: [UInt8], request: [UInt8]?) {}

    /// What an incoming command is. The older scheme marks an answer with the top bit and puts a
    /// status byte first; the newer one has a kind in bits 7 and 8.
    enum Incoming { case answer(UInt16, [UInt8]), failure(UInt16), report(UInt16, [UInt8]) }
    class func sort(_ command: UInt16, _ payload: [UInt8]) -> Incoming? {
        guard command & 0x8000 != 0, let status = payload.first else { return nil }
        let request = command & 0x7FFF
        return status == 0 ? .answer(request, Array(payload.dropFirst())) : .failure(request)
    }

    final class func sortNewer(_ command: UInt16, _ payload: [UInt8]) -> Incoming? {
        let request = command & ~0x0180
        switch command & 0x0180 {
        case 0x0080: return .report(request, payload)
        case 0x0100: return .answer(request, payload)
        case 0x0180: return .failure(request)
        default: return nil
        }
    }

    final override func received(_ bytes: [UInt8]) {
        for message in parser.feed(bytes) where message.vendor == Self.vendor {
            switch Self.sort(message.command, message.payload) {
            case let .answer(command, payload):
                guard let current = queue.current, current.command == command else { continue }
                read(command, payload, request: current.payload)
                queue.answered()
            case let .failure(command):
                if queue.current?.command == command { queue.answered() }
            case let .report(command, payload):
                read(command, payload, request: nil)
            case nil: break
            }
        }
    }
}
