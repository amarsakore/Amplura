# Architecture

Buds Control is one SwiftUI process with no dependencies, no helper and no server. This page describes how it's put
together. For what goes over the air, see [PROTOCOLS.md](PROTOCOLS.md).

- [Layers](#layers)
- [Finding the right driver](#finding-the-right-driver)
- [Connection life cycle](#connection-life-cycle)
- [Talking to the buds](#talking-to-the-buds)
- [Showing only what exists](#showing-only-what-exists)
- [When a pair doesn't answer](#when-a-pair-doesnt-answer)
- [Handing over between the Mac and a phone](#handing-over-between-the-mac-and-a-phone)
- [Battery](#battery)
- [Storage, network and permissions](#storage-network-and-permissions)
- [Testing](#testing)

## Layers

```mermaid
flowchart TB
    subgraph App["App (SwiftUI)"]
        M["main.swift<br>menu bar scene, command line"]
        V["MenuView · MoreControls · SettingsView · HUD"]
        AM["AppModel<br>shortcuts, notifications, preferences"]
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
        BA["BasicDriver"]
    end
    subgraph System
        RF["IOBluetooth RFCOMM"]
        LE["LowEnergyLink<br>CoreBluetooth"]
        CA["AudioRouting<br>CoreAudio"]
    end
    V --> AM --> C
    M --> AM
    C --> S
    C --> B
    B --- O & BR & BA
    BR --- G
    C --> RF & LE & CA
```

| Part | Files | Job |
|---|---|---|
| Controller | `BudsController.swift` | Everything that's the same for every pair: the link, retries, several pairs, hand-over, your EQ presets, remembered settings |
| Driver interface | `BudsDriver.swift` | The driver list, the `BudsLink` protocol a driver talks through, and the base class |
| Shared state | `BudsModel.swift` | `BudsState` and the modes, levels, gestures and switches all brands map to |
| OnePlus, OPPO, realme | `OppoDriver.swift`, `OppoProtocol.swift`, `OppoDevices.swift`, `DeviceCatalog*.swift` | The HeyMelody protocol and its model catalog |
| Other brands | `Brands/` | One driver per protocol, on top of `BrandDriver` or `GaiaDriver` |
| Everything else | `BasicDriver.swift`, `MacBattery.swift` | What works with any Bluetooth audio device |

Views read the buds' state straight from the controller (`buds.left`, `buds.mode`), which forwards to the driver's
`BudsState` by dynamic member lookup. A driver sets `state` freely; only real changes are published, so an unchanged
reading costs no redraw.

Everything runs on the main thread. Bluetooth callbacks that arrive elsewhere are moved there first, so drivers need no
locks.

## Finding the right driver

`BudsDrivers.type(for:)` picks a driver for a paired device in this order:

1. **Control service.** The first driver whose service UUID is in the device's SDP records. This also works for renamed
   buds. EarFun comes before OPPO because the two share a service UUID, so EarFun's counts only with its name.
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
Mac** and picking another pair page them.

| Situation | What happens |
|---|---|
| Buds just connected | Wait 3 s before opening the channel. Opened at 1.5 s it hangs while the audio profiles are being set up; by 3 s it takes under 0.2 s |
| A channel doesn't open in 3 s | Try the next channel the device advertises |
| Stuck in "Connecting…" for 8 s | Start over |
| Two failed opens in a row | Wait 6 s, then 12 s, and so on up to 5 minutes. A real connect event resets it |
| A request gets no answer in 3 s | The link is dead; reconnect |
| The Mac wakes | Send a refresh after 2 s. A live link is left alone, a dead one is replaced |
| macOS reopens a channel by itself | Adopt it. Asking for it again would only get "already connected" |
| Every 3 s | Safety net: if the buds are here and the app isn't talking to them, connect |
| Every 30 s | Read what can change without the buds saying so |

## Talking to the buds

A driver never touches Bluetooth. It gets a `BudsLink` with `write(_:)` and receives raw bytes in `received(_:)`. The link
is an RFCOMM channel for most brands and a pair of GATT characteristics for JBL and boAt, found by
`LowEnergyLink`: macOS doesn't say which LE device belongs to which headset, so it matches the name, prefers the
strongest signal, and then checks for the service.

RFCOMM is a byte stream, so frames can arrive split or joined. Each driver keeps a buffer, looks for its start marker,
checks length limits and the checksum, and on a mismatch drops a byte and searches again. A length field can't make the
app wait for an absurd amount of data.

`RequestQueue` sends one request at a time. The next goes out when the answer arrives or after a timeout of 1 to 2 s, so a
command the buds ignore doesn't block the rest. Work planned for later runs through `after(_:)`, which drops it if the
link has changed since.

Settings change on screen at once and are corrected if the buds disagree.

## Showing only what exists

A control needs evidence from the pair itself:

```swift
case .noiseControl: state.mode != nil && !noiseModes.isEmpty
case .equalizer:    state.eqID != nil && !(eqPresets.isEmpty && state.customEQs.isEmpty)
case .lowLatency:   state.gameMode != nil
```

- **OnePlus, OPPO and realme** buds send a bitmap of the commands they support. Only those are sent, and the catalog
  adds which noise modes and presets the model has.
- **Sony** headphones send a list of functions, which decides what is asked.
- **Other brands** are asked for each documented setting, and what they answer is shown.

Whether something is a pair of buds or headphones follows the same idea: left and right battery levels settle it, then
the Bluetooth name, then a single level. The icons, the wording and the battery row follow from that.

## When a pair doesn't answer

Drivers for other brands were written from documentation, so a model may behave differently from what's known. The buds
must never be worse off for that:

- If the control channel fails to open twice (once over LE), or opens but tells the driver nothing within 6 s, the pair
  gets `BasicDriver` until it connects again or you choose **Reconnect**.
- A common cause is the maker's phone app holding the channel.
- Some brands have no fallback channel on purpose. Opening the wrong one can switch Sennheiser headphones off.

## Handing over between the Mac and a phone

With multipoint, buds stay connected to both devices, but the phone often can't take the audio while the Mac holds it.

- **Release to phone** closes the control channel and the Mac's Bluetooth connection. The Mac stays paired.
- **Use on this Mac** pages the buds every 4 s for up to 30 s, opens the channel and makes them the sound output again.
- **On its own (optional):** if the Mac has played nothing for a while and the buds report another connected device, they're
  released after a countdown you can cancel. When something then plays on the Mac for 2 s, the speakers are muted and the
  buds brought back. The speakers are never left muted for more than 20 s, or when the app quits.

## Battery

| Source | Used for | Gives |
|---|---|---|
| The brand's protocol | Pairs with a driver | Left, right, case, charging |
| Google Fast Pair message stream | Other earbuds that have the service; the app only listens | Left, right, case, charging |
| macOS | Everything else | Often one level, without charging |

There is no public API for the macOS levels. The app checks that each property exists before reading it, so on a macOS
version without them it shows no level instead of failing. Most buds report the case only while its lid is open, so the
last level stays, dimmed, with its time in the tooltip.

## Storage, network and permissions

- **Preferences** are in `UserDefaults` under `io.github.amarsakore.budscontrol`: options, shortcuts, your EQ presets, the
  last case level and remembered settings, the last three per pair by Bluetooth address.
- **Packet log:** in memory only, and only while developer options are on.
- **Network:** `api.github.com` for an update check and `github.com` for the download, when you ask or with the daily
  check on (off by default). The app is ad-hoc signed, so an update is checked for the right bundle ID and a newer
  version, not for a signature.
- **Permissions:** Bluetooth, and notifications if you turn them on. Shortcuts use Carbon hot keys, which need no
  Accessibility access.

## Testing

There's no test target in the repository yet. Changes are checked with a harness that replaces the Bluetooth, clock and
audio layers with simulated ones and runs the app's real sources:

| Check | Result |
|---|---|
| Drivers against recorded messages (8 Samsung, 4 Sony, 24 Soundcore), over 1,000 Xiaomi login vectors and garbage input | 631 passed |
| Ten models of other brands through the whole app: connect, read, change, disconnect, release, silent and refused channels | 202 passed |
| Connection scenarios: sleep, several pairs, hand-over, fallback | 46 passed |
| Touch & hold modes and dual connection, with simulated OnePlus, OPPO and realme buds | 143 passed |
| Randomized OnePlus, OPPO and realme sessions, 1.5.0 against 2.0.0 | 2,000 identical |
| Real OnePlus Buds 4: read everything, switch noise control, EQ and low latency, release and take back | passed on 2.0.0 |

The recordings belong to other projects and aren't included here.
