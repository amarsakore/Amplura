import SwiftUI
import IOBluetooth

struct BudsControlApp: App {
    @ObservedObject private var model = AppModel.shared
    @ObservedObject private var buds = AppModel.shared.buds
    @AppStorage("menuBarBattery") private var menuBarBattery = MenuBarBattery.off
    @ObservedObject private var updates = AppModel.shared.updates

    init() {
        AppModel.shared.start()
    }

    var body: some Scene {
        MenuBarExtra {
            MenuView(buds: buds, updates: updates)
        } label: {
            // Earbuds or headphones inside a ring showing their battery; dimmed while disconnected.
            Image(nsImage: MenuBarIcon.image(level: buds.budsBattery, connected: buds.link == .connected,
                                             symbol: buds.symbol,
                                             text: menuBarBattery.text(left: buds.left, right: buds.right, single: buds.single)))
        }
        .menuBarExtraStyle(.window)

        Window("\(appName) Settings", id: "settings") {
            SettingsView(model: model)
        }
        .windowResizability(.contentSize)
        .windowToolbarStyle(.unified)
        .defaultSize(width: 560, height: 600)
        .defaultPosition(.center)
    }
}

let args = CommandLine.arguments
if args.contains("--sdp") {
    // Lists the RFCOMM services the buds advertise, to debug channel selection.
    let paired = (IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice]) ?? []
    guard let d = paired.first(where: { $0.isConnected() && ($0.name ?? "").lowercased().contains("buds") }) else {
        print("no connected buds"); exit(1)
    }
    print("performSDPQuery:", d.performSDPQuery(nil))
    DispatchQueue.main.asyncAfter(deadline: .now() + 6) {
        for case let r as IOBluetoothSDPServiceRecord in d.services ?? [] {
            var ch: BluetoothRFCOMMChannelID = 0
            let hasRFCOMM = r.getRFCOMMChannelID(&ch) == kIOReturnSuccess
            print("\(r.getServiceName() ?? "?")  rfcomm=\(hasRFCOMM ? String(ch) : "-")")
        }
        exit(0)
    }
    RunLoop.main.run()
} else if let i = args.firstIndex(of: "--watch") {
    // Logs everything the buds send, for N seconds.
    let seconds = Double(args.count > i + 1 ? args[i + 1] : "60") ?? 60
    let started = Date()
    func stamp() -> String { String(format: "[%6.2fs] ", Date().timeIntervalSince(started)) }
    let buds = BudsController()
    buds.log = { dir, text in
        let arrow = switch dir { case .sent: "-> "; case .received: "<- "; case .info: "" }
        print(stamp() + arrow + text); fflush(stdout)
    }
    buds.onHostsChange = { hosts in
        print(stamp() + "HOSTS " + hosts.map { "\($0.name) connected=\($0.connected) self=\($0.isThisMac)" }
            .joined(separator: " | ")); fflush(stdout)
    }
    buds.start()
    DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { exit(0) }
    RunLoop.main.run()
} else if let i = args.firstIndex(of: "--scan") {
    // Sends every query once and prints the last reply to each, for diffing between states.
    let label = args.count > i + 1 ? args[i + 1] : "scan"
    let buds = BudsController()
    var replies: [UInt16: [UInt8]] = [:]
    buds.onDriver = { ($0 as? OppoDriver)?.onFrame = { f in replies[f.command] = f.payload } }
    buds.start()
    var queries: [(UInt16, [UInt8])] = (UInt16(0x0101)...UInt16(0x0120)).map { ($0, []) }
    queries.append((0x010C, [0x01, 0x01]))
    queries.append((0x010D, [0x2F] + Array(UInt8(1)...UInt8(0x2F))))
    DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
        for (n, q) in queries.enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(n) * 0.09) { buds.oppo?.sendRaw(command: q.0, payload: q.1) }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + Double(queries.count) * 0.09 + 2) {
            for cmd in replies.keys.sorted() {
                print(label, String(format: "0x%04X", cmd), replies[cmd]!.map { String(format: "%02X", $0) }.joined(separator: " "))
            }
            exit(buds.link == .connected ? 0 : 1)
        }
    }
    RunLoop.main.run()
} else if let i = args.firstIndex(of: "--raw") {
    // Sends each "CMD:PAYLOAD" (hex) argument 2.5 s apart and logs every packet.
    let started = Date()
    let buds = BudsController()
    buds.log = { dir, text in
        let arrow = switch dir { case .sent: "-> "; case .received: "<- "; case .info: "" }
        print(String(format: "[%6.2fs] ", Date().timeIntervalSince(started)) + arrow + text); fflush(stdout)
    }
    buds.start()
    let commands = args[(i + 1)...].map { $0.split(separator: ":", omittingEmptySubsequences: false).map(String.init) }
    for (n, parts) in commands.enumerated() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 4 + Double(n) * 2.5) {
            let digits = Array(parts.count > 1 ? parts[1] : "")
            let payload = stride(from: 0, to: digits.count - 1, by: 2).compactMap { UInt8(String(digits[$0...$0 + 1]), radix: 16) }
            buds.oppo?.sendRaw(command: UInt16(parts[0], radix: 16) ?? 0, payload: payload)
        }
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 6 + Double(commands.count) * 2.5) { exit(0) }
    RunLoop.main.run()
} else if let i = args.firstIndex(of: "--cli") {
    // Command-line mode for debugging and scripting, e.g.:
    //   BudsControl.app/Contents/MacOS/BudsControl --cli status
    //   BudsControl.app/Contents/MacOS/BudsControl --cli anc|transparency|off|smart|max|moderate|mild
    //   ... --cli eq=0 | custom=5,0,3,1,4,3 | lowlatency=on | find=on | gesture=left,doubleTap,next
    //   ... --cli callgesture=left,hold,decline | slide=left,switchTrack | holdmodes=anc,transparency
    //   ... --cli status --basic   treats the buds as a brand the app doesn't know
    let action = args.count > i + 1 ? args[i + 1] : "status"
    let buds = BudsController()
    let started = Date()
    buds.log = { dir, text in
        let arrow = switch dir { case .sent: "-> "; case .received: "<- "; case .info: "" }
        print(String(format: "[%5.0fms] ", Date().timeIntervalSince(started) * 1000) + arrow + text)
    }

    // Like a shortcut press: request the mode right away, before the link is even up.
    if let mode = NoiseMode(rawValue: action) {
        buds.setMode(mode)
    } else if let level = ANCLevel(rawValue: action) {
        buds.setMode(.anc, level: level)
    }
    buds.start()

    // Settings beyond noise control need the buds' current state first, so wait for it.
    let parts = action.split(separator: "=", maxSplits: 1).map(String.init)
    if parts.count == 2 {
        var done = false
        Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { _ in
            guard !done, buds.link == .connected, buds.eqID != nil, !buds.gestures.isEmpty else { return }
            // Settings that change a value need it read first.
            if parts[0] == "bass", buds.bassLevel == nil { return }
            if parts[0] == "prompt", buds.promptVolume == nil { return }
            if parts[0] == "switch", buds.switches.isEmpty { return }
            done = true
            let value = parts[1]
            switch parts[0] {
            case "eq": UInt8(value).map(buds.setEQ)
            case "custom": buds.setCustomEQ(gains: value.split(separator: ",").compactMap { Int($0) })
            case "lowlatency": buds.setGameMode(value == "on")
            case "switch":
                let g = value.split(separator: ",").map(String.init)
                if g.count == 2, let s = BudsSwitch.allCases.first(where: { "\($0)" == g[0] }) { buds.setSwitch(s, g[1] == "on") }
            case "prompt": Int(value).map(buds.setPromptVolume)
            case "bass": Int(value).map(buds.setBassLevel)
            case "find": buds.findBuds(value == "on")
            case "gesture":
                let g = value.split(separator: ",").map(String.init)
                if g.count == 3, let side = EarSide.allCases.first(where: { "\($0)" == g[0] }),
                   let gesture = Gesture.allCases.first(where: { "\($0)" == g[1] }),
                   let act = GestureAction.allCases.first(where: { "\($0)" == g[2] }) {
                    buds.setGesture(act, for: gesture, side: side)
                }
            case "holdmodes":
                let modes = Set(value.split(separator: ",").compactMap { HoldMode(rawValue: String($0)) })
                buds.setHoldModes(modes)
            case "slide":
                let g = value.split(separator: ",").map(String.init)
                if g.count == 2, let side = EarSide.allCases.first(where: { "\($0)" == g[0] }),
                   let act = SlideAction.allCases.first(where: { "\($0)" == g[1] }) {
                    buds.setSlide(act, side: side)
                }
            case "callgesture":
                let g = value.split(separator: ",").map(String.init)
                if g.count == 3, let side = EarSide.allCases.first(where: { "\($0)" == g[0] }),
                   let gesture = CallGesture.allCases.first(where: { "\($0)" == g[1] }),
                   let act = CallAction.allCases.first(where: { "\($0)" == g[2] }) {
                    buds.setCallGesture(act, for: gesture, side: side)
                }
            default: print("unknown action \(parts[0])")
            }
        }
    }

    DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
        print("device:  \(buds.deviceName) [\(buds.productID ?? "?")] \(buds.link)")
        print("mode:    \(buds.mode?.rawValue ?? "unknown")\(buds.level.map { " (\($0.rawValue))" } ?? "")"
              + (buds.oppo?.noiseBit.map { " [bit \($0)]" } ?? ""))
        let mac = buds.macBattery
        print("macOS:   L \(mac?.left?.level ?? -1)%  R \(mac?.right?.level ?? -1)%  case \(mac?.caseBattery?.level ?? -1)%  one level \(mac?.single?.level ?? -1)%")
        print("pairs:   \(buds.pairs.map { $0.name + ($0.id == buds.currentPair ? " (shown)" : "") })")
        if buds.isBasic {
            print("basic:   one level \(buds.single?.level ?? -1)%, charging \(buds.budsCharging), Fast Pair channel \(buds.channelID.map(String.init) ?? "none")")
        }
        print("battery: L \(buds.left?.level ?? -1)%  R \(buds.right?.level ?? -1)%  case \(buds.caseBattery?.level ?? -1)%"
              + (buds.caseBattery == nil ? buds.lastCase.map { " (last \($0.level)% at \($0.date))" } ?? "" : ""))
        print("eq:      \(buds.eqID.map(String.init) ?? "?") \(buds.currentEQ?.name ?? "")"
              + (buds.activeCustomEQ.map { " " + $0.bands.map { "\($0.hz)Hz:\($0.gain)" }.joined(separator: " ") } ?? ""))
        print("lowlat:  \(buds.gameMode.map { $0 ? "on" : "off" } ?? "?")")
        print("hold:    " + (buds.holdModes.map { set in HoldMode.allCases.filter(set.contains).map(\.rawValue).joined(separator: ",") } ?? "-")
              + " of " + buds.holdModeChoices.map(\.rawValue).joined(separator: ","))
        print("switches: " + BudsSwitch.allCases.map { "\($0)=\(buds.switches[$0].map { $0 ? "on" : "off" } ?? "-")" }
              .joined(separator: " "))
        print("prompt:  \(buds.promptVolume.map(String.init) ?? "-")  bass level: \(buds.bassLevel.map(String.init) ?? "-")"
              + "  firmware: \(buds.firmware ?? "-")  events: " + (buds.oppo?.offeredEvents ?? []).sorted().map { String(format: "%02X", $0) }.joined(separator: " "))
        print("model:   \(buds.driver?.modelName ?? "not in catalog"), capability bits: "
              + (buds.oppo?.capabilities.map { "\($0.count)" } ?? "none"))
        print("modes:   \(buds.availableModes.map(\.rawValue)) levels: \(buds.availableLevels.map(\.rawValue))")
        print("shows:   " + DeviceFeature.allCases.filter(buds.supports).map { "\($0)" }.joined(separator: " "))
        for side in EarSide.allCases {
            print("gesture: \(side) " + Gesture.allCases.map { "\($0)=\(buds.gestures[side]?[$0].map { "\($0)" } ?? "?")" }
                .joined(separator: " "))
            print("slide:   \(side) \(buds.slides[side].map { "\($0)" } ?? "?")")
            print("call:    \(side) " + CallGesture.allCases.map { "\($0)=\(buds.callGestures[side]?[$0].map { "\($0)" } ?? "?")" }
                .joined(separator: " "))
        }
        exit(buds.link == .connected ? 0 : 1)
    }
    RunLoop.main.run()
} else {
    #if AMPLURA
    FirstLaunch.copySettings()
    AmpluraApp.main()
    #else
    BudsControlApp.main()
    #endif
}
