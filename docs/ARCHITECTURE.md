# Architecture

Amplura is one SwiftUI process with no dependencies, no helper, no audio driver and no server. This page describes how the code is
organised. For the Bluetooth messages of each brand, see [PROTOCOLS.md](PROTOCOLS.md).

- [Layers](#layers)
- [The interface](#the-interface)
- [The mixer](#the-mixer)
- [Finding the right driver](#finding-the-right-driver)
- [Connection life cycle](#connection-life-cycle)
- [Talking to the buds](#talking-to-the-buds)
- [Showing only what a pair has](#showing-only-what-a-pair-has)
- [When a pair doesn't answer](#when-a-pair-doesnt-answer)
- [Handing over between the Mac and a phone](#handing-over-between-the-mac-and-a-phone)
- [Battery](#battery)
- [Storage, network and permissions](#storage-network-and-permissions)
- [Testing](#testing)

## Layers

```mermaid
flowchart TB
    subgraph App["App (SwiftUI)"]
        M["main.swift<br>app, command line"]
        V["GlassPanel · AmpluraMenu · AmpluraSettings · HUD"]
        AM["AppModel<br>shortcuts, notifications, preferences"]
    end
    subgraph Sound["Sound"]
        MX["Mixer<br>settings for each app and output"]
        ME["MixEngine<br>taps, effects, outputs"]
    end
    subgraph Core
        C["BudsController<br>link, reconnect, hand-over, pairs, saved EQs"]
        S["BudsState<br>what every brand shares"]
    end
    subgraph Drivers
        B["BudsDriver"]
        O["OppoDriver"]
        BR["BrandDriver"]
        G["GaiaDriver"]
        AP["AppleDriver"]
        BA["BasicDriver"]
    end
    subgraph System
        RF["IOBluetooth RFCOMM"]
        LE["LowEnergyLink<br>CoreBluetooth"]
        CA["CoreAudio"]
    end
    V --> AM --> C
    V --> MX --> ME --> CA
    M --> AM
    C --> S
    C --> B
    B --- O & BR & AP & BA
    BR --- G
    C --> RF & LE & CA
```

| Part | Files | Job |
|---|---|---|
| Sound | `Sound/` | [The mixer](#the-mixer), the panel and the settings window |
| Controller | `BudsController.swift` | Everything that's the same for every pair: the link, retries, several pairs, hand-over, your EQ presets, remembered settings |
| Driver interface | `BudsDriver.swift` | The driver list, the `BudsLink` protocol a driver talks through, and the base class |
| Shared state | `BudsModel.swift` | `BudsState` and the modes, levels, gestures and switches all brands map to |
| OnePlus, Oppo, Realme | `OppoDriver.swift`, `OppoProtocol.swift`, `OppoDevices.swift`, `DeviceCatalog*.swift` | The HeyMelody protocol and its model catalog |
| Other brands | `Brands/` | One driver per protocol, on top of `BrandDriver` or `GaiaDriver` |
| AirPods | `Brands/AppleDriver.swift`, `MacEarbuds.swift` | What macOS itself offers for them |
| Everything else | `BasicDriver.swift`, `MacEarbuds.swift` | What works with any Bluetooth audio device |

Views read the buds' state straight from the controller (`buds.left`, `buds.mode`), which forwards to the driver's
`BudsState` by dynamic member lookup. A driver sets `state` freely; only real changes are published, so an unchanged
reading costs no redraw.

Everything runs on the main thread. Bluetooth callbacks that arrive elsewhere are moved there first, so drivers need no
locks.

## The interface

- **The panel isn't a `MenuBarExtra`**, which puts its content on a flat grey box. `GlassPanel.swift` has the menu bar icon
  and a clear window below it, never behind the notch. The window reaches the bottom of the screen and doesn't resize
  while it's open; resizing it frame by frame made the panel jitter. Only the glass in it moves, on SwiftUI's own
  animation. Clicks on the clear part go to whatever is behind and close the panel.
- **Closed windows are removed from memory.** SwiftUI keeps the views of a closed window, which is most of the app's memory, so
  `GlassPanel` throws its hosting view away 20 s after closing and makes it again when the pointer reaches the icon (40 to
  160 ms). `SettingsWindow` exists only while it's open. For the same reason the app has no SwiftUI scenes: AppKit
  starts it (`AmpluraApp.main`), and `MainMenu` provides ⌘W, ⌘, and the shortcuts for editing text.
- **`MallocSpaceEfficient`** in the Info.plist makes macOS's allocator give freed memory back. Apple doesn't document it; where
  it's unknown it does nothing.
- **One panel, two sizes** (`PanelState.big`). It's small when the app starts. After that it opens in the size it last had.
- **The header shows the current output:** the buds with their battery ring when the sound goes to them, otherwise the output's
  own symbol and volume. With one output the header already names it, so the list is left out.
- **One grid** (`PanelStyle`). In both sizes icons are centred in a 30 pt column 14 pt from the edge, text starts 10 pt
  after it, controls end 14 pt from the other edge, buttons, menus and fields are 24 pt high and selectors 28 pt. The small
  panel has 12 pt beside every hairline and 8 pt between controls; the big one has 32 pt rows, 4 pt apart.
- **The earbuds' part is laid out from what the pair can do** (`BudsGrid`): two columns of the same length on the same
  lines. With an odd number of controls, a button that opens Settings fills the last place, so there's never an empty gap.
- **Several pairs:** the controls are for the one the Mac plays to and follow it (`outputChanged`). `PairSwitch` shows them
  side by side. A pair picked there stays (`picked`) until the sound goes somewhere else, and picking one doesn't move
  the sound. The app talks to one pair at a time; the other's level is the one macOS has, or the last one the app read.
  `SteadyHeight` keeps the panel from folding up while the other pair answers.
- **A slider moves many times a second,** so levels are objects of their own (`SoundLevel`, `SourceState`) and only the row
  that shows one follows it (`Following`). A menu is redrawn only when what it lists changes (`MenuContents`). Putting a
  level back into a `@Published` of `SoundController` or `Mixer` makes every step redraw the whole panel, ten times the
  work.
- **Text has two styles:** headings (11 pt semibold) and everything else (10 pt medium). What's selected shows in its colour
  and pill, never in bolder text.

## The mixer

```mermaid
flowchart LR
    P["Mixer<br>decides how each app should sound"] -- plan --> E["MixEngine<br>changes the sound to match"]
    E --> T["TapInput<br>process tap per app"]
    T --> D["MixDSP<br>3D, filters, gain, even volume,<br>crossfeed, limiter"]
    D --> R["Ring + resampler"] --> O["OutputBus<br>one per output"]
```

| File | What it does |
|---|---|
| `Mixer.swift` | The settings for each app and output, groups, quick configs, shortcuts, timed mutes, turning others down during calls, and the list of apps. Turns them and what's playing into a plan for the engine. |
| `MixEngine.swift` | Carries out the plan: which apps it taps, when, and on which output they play. Restarts when Core Audio stops responding. |
| `MixParts.swift` | `TapInput` listens to apps with a Core Audio process tap; `OutputBus` mixes and plays on one output. |
| `MixDSP.swift` | Filters, gain, even volume, crossfeed, a look-ahead limiter at −1 dBFS, the lock-free ring between the two and the resampler that keeps two clocks together. |
| `Spatial.swift` | 3D Sound: spreads the stereo over seven speakers and renders them for headphones with Apple's `AVAudioEnvironmentNode`, by hand on the audio thread. |
| `MixSettings.swift` | The settings of an app or output, the equalizer presets, and the filters and levels calculated from them. |
| `EffectUnits.swift`, `HeadphoneEQ.swift` | Audio Units (in their own process), and AutoEq's headphone profiles. |
| `SoundApps.swift` | Which apps play, and where. Helpers count as the app they belong to. |
| `SoundController.swift`, `SystemSounds.swift` | The Mac's output, microphone and alerts. |
| `Recorder.swift` | Records the Mac or one app to `~/Music/Amplura`. |
| `MixerViews.swift`, `EffectViews.swift`, `BudsSection.swift` | The big panel, the effects of a row, and the earbuds' part. |
| `AmpluraSettings.swift`, `SoundLink.swift` | The settings window, and links. |

Things that aren't obvious:

- If you change nothing about an app, its sound isn't tapped: it has no delay and uses no processor time. While nothing plays, the engine is stopped.
- A tap mutes the original only while it's being read and belongs to the app's process, so if Amplura quits or crashes, macOS plays the normal sound by itself.
- The tap sits in an aggregate device of its own. With the output in there too, Core Audio lines it up with that output, which on Bluetooth adds ~185 ms.
- On several outputs at once, each tells how long a sound takes from the ring to the ear (`lag`), its own queue included, and the quicker ones wait for the slowest.
- Amplura plays to the output itself. `BudsAudio.isRunning` therefore asks whether *other* apps are playing (`Playback.routed`), or the buds would never be handed to the phone when the Mac goes silent.
- Outputs Amplura does the volume for stay turned down while the Mac plays elsewhere (`Plan.held`): each has a tap of its own that's ready before anything plays there. Made only when the Mac switches, it comes too late, and the sound is heard at full volume until then.
- What's turned down is never muted late to avoid a gap. Only a sound that was at its full level until now goes on until Amplura's is ready (`MixEngine.full`).
- Siri's listener (`com.apple.CoreSpeech`) counts as playing on the speakers whenever anything else does, so it's ignored.
- The booster's 125, 150, 175 and 200% play at 1.5, 2, 2.5 and 3 times the level. Below 100% an app's slider follows the ear (its square).
- Outputs without a volume of their own get one from Amplura. So do those whose volume can be read but not set, and plugged-in
  ones where you switch on *Use Amplura's volume* because their own does nothing. Their own volume then stays as it is
  until you switch it off again.
- Even volume measures loudness without the lowest bass, aims for −18 dB, turns loud parts down in about a tenth of a second and quiet parts up over two seconds. Below −50 dB it holds still, so silence isn't turned up to hiss.
- Crossfeed gives each ear some of the other side's lower sounds, 0.3 ms late. It only touches what differs between the sides, so voices in the middle stay as they are.
- 3D Sound comes first in the chain, so the equalizers still shape what it makes. The bass below 120 Hz goes around it and is added back in time. Changing the room or the mode fades the old 3D out before the new one fades in, and once 3D is off, silence is played through it for 4 seconds so it doesn't start with an old echo when switched back on. 3D for everything replaces an app's own 3D on the same output, and the earbuds' own 3D audio replaces Amplura's: only one is used at a time.
- An app that plays and uses the microphone counts as in a call. Other apps get quieter one second after the call begins and return to normal two seconds after it ends. Their saved volume isn't changed.
- An app you remove from the list disappears when it stops playing, even if it has settings. It appears again the next time it plays.
- A quick config can start by itself, when an output connects or an app opens. Each output or app starts one config.
- Headphone profiles are fetched from AutoEq on GitHub, and only when someone searches for one.

**Links.** `open "amplura://config/Evening"` does what the panel does, for Shortcuts and scripts: `config/Name`,
`output/Name`, `volume/50`, `volume/Spotify/50`, `mute`, `mute/Spotify`, `panel`.

**Virtual devices.** Loopback drivers and outputs joined in Audio MIDI Setup come last in every list, or not at all if they're switched off (`SoundDevice.virtualKey`); what was already sent to one still goes there. The Mac never switches to one by itself, and they never lead a group. Devices that apps make for themselves, Amplura's own included, are left out.

**What it can't do without a driver.** An app's sound can only be handed to another app as a microphone through a loopback driver, such as BlackHole. If one is installed, it's among an app's outputs. Effects on the microphone and groups that show up in System Settings would need one too.

## Finding the right driver

`BudsDrivers.type(for:)` picks a driver for a paired device in this order:

1. **Control service.** The first driver whose service UUID is in the device's SDP records. This also works for renamed
   buds. EarFun comes before Oppo because the two share a service UUID, so EarFun's counts only with its name.
2. **Not a speaker.** Phones, computers, loudspeakers and car stereos are dropped by Bluetooth device class.
3. **Name.** The first driver that knows the Bluetooth name.
4. **Anything else** with the headset or headphones device class gets `BasicDriver`.

When several pairs are connected, the one you picked in the ••• menu comes first, then pairs that advertise a known
control service, then pairs known by name, then the pair the Mac is playing to.

## Connection life cycle

```mermaid
stateDiagram-v2
    [*] --> Searching
    Searching --> Connecting: macOS connects the buds
    Connecting --> Connected: channel opens
    Connecting --> Searching: no channel opens
    Connected --> Searching: buds leave or stop answering
    Connected --> Released: Release to phone
    Released --> Connecting: Use on this Mac
```

The app never asks buds to connect on its own. It waits for macOS to connect them; only **Reconnect**, **Use on this
Mac** and picking another pair make the app ask them to connect.

| Situation | What happens |
|---|---|
| Buds just connected | Wait 3 s before opening the channel. Opened at 1.5 s it hangs while the audio profiles are being set up; by 3 s it takes under 0.2 s |
| A channel doesn't open in 3 s | Try the next channel the device advertises |
| Stuck in "Connecting…" for 8 s | Start over |
| Two failed opens in a row | Wait 6 s, then 12 s, and so on up to 5 minutes. A real connect event resets it |
| A request gets no answer in 3 s | Treat the link as lost and reconnect |
| The Mac wakes | Send a refresh after 2 s. A live link is left alone, a dead one is replaced |
| macOS reopens a channel by itself | Adopt it. Asking for it again would only get "already connected" |
| Every 3 s | If the buds are connected to the Mac but the app has no link to them, connect |
| Every 30 s | Read the settings that can change without the buds reporting it |

## Talking to the buds

A driver never touches Bluetooth. It gets a `BudsLink` with `write(_:)` and receives raw bytes in `received(_:)`. The link
is an RFCOMM channel for most brands and a pair of GATT characteristics for JBL and Boat, found by
`LowEnergyLink`: macOS doesn't say which LE device belongs to which headset, so it matches the name, prefers the
strongest signal, and then checks for the service.

RFCOMM is a byte stream, so frames can arrive split or joined. Each driver keeps a buffer, looks for its start marker,
checks length limits and the checksum, and on a mismatch drops a byte and searches again. A length field can't make the
app wait for an absurd amount of data.

`RequestQueue` sends one request at a time. The next goes out when the answer arrives or after a timeout of 1 to 2 s, so a
command the buds ignore doesn't block the rest. Work planned for later runs through `after(_:)`, which drops it if the
link has changed since.

Settings change on screen at once and are corrected if the buds disagree.

## Showing only what a pair has

A control appears only when the pair has reported the setting behind it:

```swift
case .noiseControl: state.mode != nil && !noiseModes.isEmpty
case .equalizer:    state.eqID != nil && !(eqPresets.isEmpty && state.customEQs.isEmpty)
case .lowLatency:   state.gameMode != nil
```

- **OnePlus, Oppo and Realme** buds send a bitmap of the commands they support. Only those are sent, and the catalog
  adds which noise modes and presets the model has.
- **Sony** headphones send a list of functions, which decides what is asked.
- **AirPods** have no channel of their own here: macOS knows their listening mode, what press and hold does and whether they
  detect ears. The app reads that every 3 s while they're connected, and reads back each change, since the buds can turn it
  down, for instance ANC with one bud out.
- **Other brands** are asked for each documented setting, and what they answer is shown.

Whether something is a pair of buds or headphones follows the same idea: left and right battery levels settle it, then
the Bluetooth name, then a single level. The icons, the wording and the battery row follow from that.

## When a pair doesn't answer

Drivers for other brands were written from documentation, so a model may behave differently from what they say. In
that case the pair still has to work with the basics:

- If the control channel fails to open twice (once over LE), or opens but tells the driver nothing within 6 s, the pair
  gets `BasicDriver` until it connects again or you choose **Reconnect**.
- A common cause is the maker's phone app holding the channel.
- Some brands have no fallback channel on purpose. Opening the wrong one can switch Sennheiser headphones off.

## Handing over between the Mac and a phone

With multipoint, buds stay connected to both devices, but the phone often can't take the audio while the Mac holds it.

- **Release to phone** closes the control channel and the Mac's Bluetooth connection. The Mac stays paired.
- **Use on this Mac** pages the buds every 4 s for up to 30 s, opens the channel and makes them the sound output again.
- **Disconnect** closes the same connection, of any Bluetooth output, but nothing brings the device back by itself, also not
  when the Mac plays. If another pair is connected, the controls are for that one from then on.
- **Automatically (optional):** if the Mac has played nothing for a while and the buds report another connected device, they're
  released after a countdown you can cancel. When something then plays on the Mac for 2 s, the speakers are muted and the
  buds brought back. The speakers are never left muted for more than 20 s, or when the app quits.

## Battery

| Source | Used for | Gives |
|---|---|---|
| The brand's protocol | Pairs with a driver | Left, right, case, charging |
| Google Fast Pair message stream | Other earbuds that have the service; the app only listens | Left, right, case, charging |
| macOS | AirPods | Left, right and case |
| macOS | Everything else | Often one level, without charging |

There is no public API for the macOS levels, nor for the AirPods' listening modes. The app checks that each property exists
before using it, so on a macOS version without them it shows nothing instead of failing. Most buds report the case only while its lid is open, so the
last level stays, dimmed, with its time in the tooltip.

## Storage, network and permissions

- **Preferences** are in `UserDefaults` under `app.amplura.mac`: options, shortcuts, the mixer, your EQ presets, the
  last case level and remembered settings, the last three per pair by Bluetooth address.
- **From Buds Control:** on the first launch its settings are copied. They're never written to.
- **Packet log:** in memory only, and only while developer options are on.
- **Network:** `api.github.com` for an update check, once a day unless that's turned off or when you ask, `github.com` for the
  download, and `raw.githubusercontent.com` for AutoEq's headphone profiles, when you search for one. An
  update is checked for the right bundle ID, a newer version and an undamaged signature, not for who signed it.
- **Signature:** releases are signed with the project's own certificate, which `build.sh` uses when its key is on the
  Mac. macOS then knows a new version as the same app and keeps its permissions. Apple doesn't know the certificate, so
  new users still have to click "Open Anyway".
- **Permissions:** Bluetooth, System Audio Recording once you change an app's sound, and notifications if you turn them on. Shortcuts use Carbon hot keys, which need no
  Accessibility access. The keyboard's volume keys do need it (`VolumeKeys.swift`): they're off until you turn them on, and
  Amplura listens for them only while the Mac plays on an output whose volume it does itself. All other keys pass through.
  `KeyPermission.swift` knows where it's allowed: the page has had three names, and since macOS 27.3 no question appears and
  an app can also be allowed for single apps only.

## Testing

There's no test target in the repository yet. Changes are checked with a harness that replaces the Bluetooth, clock and
audio layers with simulated ones and runs the app's real sources:

| Check | Result |
|---|---|
| AirPods, seven kinds: modes, refused changes, press and hold, an older macOS | 43 passed |
| Ten models of other brands through the whole app: connect, read, change, disconnect, release, and pairs that don't answer or refuse the connection | 212 passed |
| Connection scenarios: sleep, hand-over, fallback, buds disconnected elsewhere | 59 passed |
| Two pairs at once, with the sound moving between them | 38 passed |
| Disconnecting a device from the Mac | 16 passed |
| Touch & hold modes and dual connection | 143 passed |
| The sound engine with real apps and real taps, measured at the output: levels, filters, gaps, clicks, two outputs, recording | 41 passed |
| One bud in the case, replayed from a recording of real Buds 4 | 11 passed |
| Mixer, settings, virtual devices and the panel: what's saved, clicks, growing, closing | 114 passed |
| Every combination of features, pairs and panel states, drawn and searched for gaps and cut-off text | 18,480 drawings, 0 problems |
| Drivers against recorded messages (8 Samsung, 4 Sony, 24 Soundcore), over 1,000 Xiaomi login vectors and garbage input | 631 passed on 2.0.0 |
| Randomized OnePlus, Oppo and Realme sessions, 1.5.0 against 2.0.0 | 2,000 identical |
| Real OnePlus Buds 4 and Galaxy Buds Pro | see [supported devices](SUPPORTED_DEVICES.md) |

The recordings belong to other projects and aren't included here.
