import AppKit
import CoreAudio
import Foundation

/// Runs the boost tap exactly while it's needed: the booster is on and some app is playing to the
/// output. The rest of the time nothing is tapped or processed, so the buds can rest, the Mac can
/// sleep, and Buds Control's "this Mac is silent" still works.
///
/// All of it happens on `queue`; starting a Bluetooth output can take a while.
final class Booster {
    enum State: Equatable {
        case off
        /// On, but nothing is playing.
        case waiting
        case boosting
        /// macOS hasn't been asked, or said no to System Audio Recording.
        case needsPermission
        case failed(String)
    }

    /// Called on the main thread.
    var onState: ((State) -> Void)?
    var log: ((String) -> Void)?

    private let queue = DispatchQueue(label: "amplura.booster", qos: .userInitiated)
    private let params: UnsafeMutablePointer<Float>

    private var device: AudioDeviceID?
    private var on = false
    private var asleep = false
    private var asking = false

    private var tap: BoostTap?
    private var state = State.off
    private var deviceListeners: [PropertyListener] = []
    private var processListener: PropertyListener?
    private var processListeners: [AudioObjectID: [PropertyListener]] = [:]
    private var checkPending = false
    private var idleStop: DispatchWorkItem?
    private var retry: DispatchWorkItem?
    private var failures = 0
    private var watchdog: DispatchSourceTimer?
    private var lastProgress = (heard: 0, played: 0)
    private var stalledFor = 0

    init() {
        params = .allocate(capacity: Param.storage)
        params.initialize(repeating: 0, count: Param.storage)
        params[Param.gain.rawValue] = 1
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: nil) { [weak self] _ in
            self?.queue.async { self?.asleep = true; self?.check() }
        }
        center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: nil) { [weak self] _ in
            // Outputs come back one by one after sleep.
            self?.queue.asyncAfter(deadline: .now() + 1) { self?.asleep = false; self?.failures = 0; self?.check() }
        }
    }

    /// The output to boost and by how much; 1 is off.
    func configure(device: AudioDeviceID?, gain: Double) {
        queue.async { [self] in
            if device != self.device {
                self.device = device
                stop()
                watchDevice()
            }
            let wasOn = on
            on = gain > 1.005
            params[Param.gain.rawValue] = Float(on ? gain : 1)
            if wasOn != on { failures = 0 }
            if wasOn, !on, tap != nil {
                // Let it glide back to normal loudness before the original takes over.
                queue.asyncAfter(deadline: .now() + 0.08) { self.check() }
            } else {
                check()
            }
        }
    }

    /// Looks again, for instance after the permission was given in System Settings.
    func recheck() { queue.async { self.failures = 0; self.check() } }

    /// Puts the normal sound back before the app quits.
    func shutdown() {
        queue.sync { on = false; stop(); processListener = nil; processListeners = [:]; deviceListeners = [] }
    }

    // MARK: Deciding

    private func check() {
        checkPending = false
        guard on, !asleep, let device else {
            stop()
            processListener = nil
            processListeners = [:]
            set(.off)
            return
        }
        switch SoundPermission.status {
        case .allowed: break
        case .denied:
            stop()
            set(.needsPermission)
            return
        case .undecided:
            set(.needsPermission)
            guard !asking else { return }
            asking = true
            SoundPermission.ask { [weak self] _ in
                self?.queue.async { self?.asking = false; self?.check() }
            }
            return
        }

        watchProcesses()
        guard Playback.othersArePlaying(on: device) else {
            retry?.cancel()
            failures = 0
            guard tap != nil else { set(.waiting); return }
            guard idleStop == nil else { return }
            // Apps stop and start between songs. Staying on for a short gap keeps the next one
            // boosted from its first note.
            let work = DispatchWorkItem { [weak self] in
                self?.idleStop = nil
                self?.stop()
                self?.check()
            }
            idleStop = work
            queue.asyncAfter(deadline: .now() + 10, execute: work)
            return
        }
        idleStop?.cancel()
        idleStop = nil
        if let tap, BoostTap.Format(of: device) != tap.format {
            log?("the output changed format")
            stop()
        }
        if tap == nil { start(device) }
    }

    /// Several things often change at once, so look once, a moment later.
    private func checkSoon(after delay: TimeInterval = 0.02) {
        guard !checkPending else { return }
        checkPending = true
        queue.asyncAfter(deadline: .now() + delay) { self.check() }
    }

    private func start(_ device: AudioDeviceID) {
        guard failures < 5 else { return }  // until the output, the app playing or the switch changes
        retry?.cancel()
        do {
            tap = try BoostTap(device: device, params: params)
            log?("boosting at \(tap?.format.rate ?? 0) Hz")
            set(.boosting)
            watch()
        } catch {
            failures += 1
            log?("\(error.localizedDescription), try \(failures)")
            if failures >= 5 { set(.failed(error.localizedDescription)); return }
            let work = DispatchWorkItem { [weak self] in self?.check() }
            retry = work
            queue.asyncAfter(deadline: .now() + 0.2 * pow(2, Double(failures - 1)), execute: work)
        }
    }

    private func stop() {
        idleStop?.cancel()
        idleStop = nil
        retry?.cancel()
        watchdog?.cancel()
        watchdog = nil
        if tap != nil { log?("normal sound") }
        tap = nil
    }

    private func set(_ new: State) {
        guard new != state else { return }
        state = new
        DispatchQueue.main.async { self.onState?(new) }
    }

    // MARK: Watching

    /// The output going to another format or away. Buds do this when a call starts or ends.
    private func watchDevice() {
        deviceListeners = []
        guard let device else { return }
        let output = kAudioObjectPropertyScopeOutput
        for address in [CA.address(kAudioDevicePropertyNominalSampleRate), CA.address(kAudioDevicePropertyDeviceIsAlive),
                        CA.address(kAudioDevicePropertyStreams, output), CA.address(kAudioDevicePropertyStreamConfiguration, output)] {
            deviceListeners.append(PropertyListener(device, address, on: queue) { [weak self] in
                self?.failures = 0
                self?.checkSoon(after: 0.25)
            })
        }
    }

    /// Apps starting and stopping to play.
    private func watchProcesses() {
        if processListener == nil {
            processListener = PropertyListener(CA.system, CA.address(kAudioHardwarePropertyProcessObjectList), on: queue) { [weak self] in
                self?.checkSoon()
            }
        }
        let me = CA.ownProcess()
        let now = Set(CA.objects(CA.system, kAudioHardwarePropertyProcessObjectList)).subtracting([me].compactMap { $0 })
        for gone in processListeners.keys where !now.contains(gone) { processListeners[gone] = nil }
        for new in now where processListeners[new] == nil {
            processListeners[new] = [CA.address(kAudioProcessPropertyIsRunningOutput),
                                     CA.address(kAudioProcessPropertyDevices, kAudioObjectPropertyScopeOutput)].map {
                PropertyListener(new, $0, on: queue) { [weak self] in self?.checkSoon() }
            }
        }
    }

    /// Once a second while boosting: sound must be coming in and going out. If Core Audio stalls, the
    /// original would stay muted, so start over, and give up after a few tries.
    private func watch() {
        lastProgress = (0, 0)
        stalledFor = 0
        var healthy = 0
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 1, repeating: 1, leeway: .milliseconds(200))
        timer.setEventHandler { [weak self] in
            guard let self, let tap = self.tap else { return }
            let now = tap.progress
            let moving = now.heard != self.lastProgress.heard && now.played != self.lastProgress.played
            self.lastProgress = now
            self.stalledFor = moving || self.idleStop != nil ? 0 : self.stalledFor + 1
            healthy = moving ? healthy + 1 : 0
            if healthy == 10 { self.failures = 0 }
            guard self.stalledFor >= 2 else { return }
            self.failures += 1
            self.log?("no sound is getting through, starting over (\(self.failures))")
            self.stop()
            if self.failures >= 5 { self.set(.failed("The booster can't hear this output")) } else { self.check() }
        }
        timer.resume()
        watchdog = timer
    }
}
