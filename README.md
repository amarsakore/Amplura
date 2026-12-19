<p align="center"><img src="docs/icon.png" width="128" alt="Buds Control icon"></p>

<h1 align="center">Buds Control</h1>

<p align="center">A native macOS menu bar app for earbuds and headphones: <b>noise control</b>, <b>battery</b>,
<b>equalizer</b>, <b>gestures</b> and more, without the phone app. Made for OnePlus, OPPO and realme, with
controls for many other brands and the basics for the rest.</p>

<p align="center">128 OnePlus, OPPO and realme models · macOS 14 or later · Apple silicon and Intel · free and open source (MIT)</p>

---

## Features

- **One-click noise control:** Off, Transparency and Noise Cancellation, plus the ANC levels your model
  has (Smart, Max, Moderate, Mild, Adaptive), in a compact popover (Liquid Glass on macOS 26, plain
  materials on 14–15).
- **Battery at a glance:** the menu bar icon is ringed by the earbuds' battery level; the popover shows
  left, right and the case (its last level, dimmed, once the lid closes). Optionally, the menu bar also shows the percentage, and a notification warns when
  a bud runs low.
- **Switch between this Mac and your phone:** with multipoint, the buds stay connected to both, but the
  phone often can't take the audio while the Mac holds on to it. **Release to phone** under the ⌄ button (or a
  global shortcut) hands the buds over, and **Use on this Mac** brings them back. Optionally, Buds Control
  lets go by itself when the Mac has been silent for a while, with a few seconds' countdown to cancel, and
  takes the buds back when the Mac starts playing audio (muting the speakers until they're back).
- **Sound output:** when the buds are connected but the Mac plays to something else, the popover says so and
  switches the sound to them in one click.
- **Other brands:** controls for Samsung, Sony, Soundcore, Huawei, Nothing, Xiaomi, Bose, Sennheiser and
  more, and battery, sound output and switching to your phone for any other earbuds or headphones (see
  [Other brands](#other-brands)). Over-ear headphones get their own icon and one battery level. With more than
  one pair, **Switch to** in the ••• menu picks which one the app shows.
- **Updates, only when you ask:** *Check for updates* in the ••• menu or Settings looks for a new release on
  GitHub and can install it in place. An optional daily check is off by default. When it's on (or when you
  check by hand) the app contacts `api.github.com` and, to install, the release download on `github.com`;
  it never contacts anything otherwise. The app is ad-hoc signed, so an update is only checked for the
  right bundle ID and a newer version, not for a signature.
- **More controls** behind the ⌄ button next to •••:
  - **Equalizer:** the built-in presets (Balanced, Vocal, Bass) and your own. **Edit** opens the six band
    sliders, where you can rename a preset, add more or delete one. Your presets are kept in the app; the
    buds have one custom slot, and picking a preset loads its name and bands into it.
  - **Low latency** mode for games and video
  - **Find my earbuds:** play a loud sound to locate them
  - **Stop gestures:** switch every tap and hold off, and **Resume** puts back what each one did. The
    slide and the call gestures stay on, so calls can still be answered from the buds.
  - **Release to phone:** hand the buds to your phone
- **Setup** (in Settings), on buds that have them:
  - **Sound:** **3D audio**, and **bass boost** with its level (−5 to +5)
  - **Golden Sound:** turn on or off the hearing profile stored on the buds (made once with the hearing
    test in HeyMelody)
  - **Fit check:** plays a short sound and reports how well each ear tip seals (good, average or poor)
  - **Gestures:** what single, double and triple tap, touch & hold and slide do on each bud, what double
    tap and touch & hold do during a call, and a switch to stop the taps
  - **Buds:** **auto play and pause** when you take a bud out and put it back, **smart volume**, **clear
    voices** and the **prompt volume** of the buds' own sounds
  - **These buds:** the model and its firmware version
- **Global keyboard shortcuts:** cycle modes or jump straight to one from any app, with an on-screen HUD.
  No Accessibility permission needed.
- **Connects on its own:** as soon as macOS connects the buds (out of the case, back in range), Buds
  Control starts talking to them. It never asks the buds to connect by itself; if they've joined only your
  phone, **Reconnect** in the ••• menu asks them to come to this Mac.
- **Remember settings:** optionally puts back the noise mode and low latency you last picked whenever the
  buds connect, since the buds reset them on their own (for example after going back in the case).
- **Developer options:** a live packet log, raw commands, every noise-mode bit the model supports,
  game mode, and the list of devices the buds are paired with.

## Requirements

- macOS 14 (Sonoma) or later, on Apple silicon or Intel
- Earbuds or headphones paired with the Mac in System Settings › Bluetooth: OnePlus, OnePlus Nord, OPPO Enco
  or realme for every feature; for the rest see [Other brands](#other-brands)

### OnePlus, OPPO and realme

Buds Control works with earbuds that use OnePlus/OPPO's HeyMelody app or realme Link: OnePlus Buds and
Nord Buds, OPPO Enco, and realme Buds. It knows **128 models** by product ID and Bluetooth name, and shows
**only the settings each model has**, such as which noise modes and ANC levels exist, its EQ presets, low
latency, find my earbuds and gestures. Each setting also has to be confirmed by the buds themselves (their
command list and an answer to the setting's query) before it appears, so nothing shows up that the buds
can't do. Buds Control only sends commands the buds list as supported, and answers the requests some
models make on their own (without an answer, the Nord Buds 3 Pro drop the link a few seconds in).

- **Tested:** OnePlus Buds 4; OnePlus Buds Pro 3 (contributed)
- **realme:** uses realme's own noise-mode numbering and gesture codes, and realme Link's four EQ
  presets where they're known.
- **Models not in the catalog** get the basics only: Off / Transparency / ANC (no levels), plus whatever
  the buds confirm they support.

### Other brands

Many other brands have controls of their own too. The app shows a setting only once the earbuds or
headphones have answered for it.

> **These have not been tested on real hardware yet.** They were written from the protocol work of the
> projects in the [credits](#protocol-references) and tested against recorded messages and simulated devices.
> If you have one of these, please [open an issue](../../issues) and say what works and what doesn't.
> They aren't in release 1.5.0; to try them, [build from source](#build-from-source).

| Brand | Models | Controls, besides battery |
|---|---|---|
| **Samsung** | Galaxy Buds, from the first ones to Buds4 Pro | noise control, presets, auto pause, fit check, find |
| **Sony** | WF, WH and WI models, LinkBuds, ULT WEAR | noise control, presets and custom EQ, auto pause, smart volume |
| **Soundcore** | about 35 Life, Liberty, Space, Sport and P models | noise control, presets and 8-band custom EQ |
| **Huawei, Honor** | FreeBuds, FreeClip, FreeLace Pro, Honor Earbuds | noise control with levels, presets, low latency, auto pause |
| **Nothing, CMF** | Ear, CMF Buds, Headphone (1), CMF Headphone Pro | noise control with levels, presets and 3-band custom EQ, bass, spatial audio, low latency, auto pause, gestures, find |
| **Xiaomi, Redmi, POCO** | Buds models that use Xiaomi Earbuds | noise control with levels, presets, low latency, auto pause, gestures, find |
| **Bose** | QuietComfort, QC Ultra, QC35, Noise Cancelling 700 | noise control, 3-band EQ, auto pause |
| **Sennheiser** | MOMENTUM 4, MOMENTUM True Wireless 4, ACCENTUM, HDB 630; MOMENTUM 3 (noise control only) | noise control, presets and 5-band custom EQ, bass boost, auto pause |
| **boAt** | Airdopes and others with a Bluetrum chip | presets, low latency, spatial audio, find |
| **JBL** | Tune Buds 2, Tune Flex 2 | noise control, low latency, find |
| **Jabra** | Evolve 65, Evolve2 55 and 65 | noise cancelling, presets and 5-band custom EQ |
| **Others** | EarFun, SOUNDPEATS, Moondrop Space Travel, 1MORE SonoFlow, UGREEN HiTune Max5c, Baseus Bowie MC1 | depends on the model: noise control, EQ, low latency |

boAt uses several chip makers and only one of them is understood, so most boAt models get the basics below.

**Every other brand, and any model above that doesn't answer,** gets what works the same for all Bluetooth
earbuds and headphones: battery, sound output, Release to phone and Use on this Mac.

- **Battery** then comes from [Google Fast Pair](https://developers.google.com/nearby/fast-pair/specifications/extensions/messagestream)
  on earbuds that have it: left, right and case, and whether they're charging. The app only listens on that
  channel and sends nothing. Otherwise it shows the level macOS has, which can be a single number, or none.
- **If the controls don't appear,** the phone app for the earbuds may be holding them. Close it, then choose
  **Reconnect** in the ••• menu.
- **Handing them over when the Mac is silent** needs earbuds that say whether the phone is connected, which
  only the OnePlus, OPPO and realme ones do here.
- When several pairs are connected, the one picked in the ••• menu comes first, then buds with their own
  controls, then the pair the Mac is playing to.

If something on your model doesn't work, please [open an issue](../../issues) with the model name.

## Install

### Download

1. Download `BudsControl.zip` from the [latest release](../../releases/latest) and unzip it.
2. Move **Buds Control** to your Applications folder and open it.
3. The app isn't notarized by Apple, so the first launch is blocked. Open
   **System Settings › Privacy & Security**, scroll down and click **Open Anyway**.
4. Allow Bluetooth access when asked.

### Build from source

Needs Apple's Command Line Tools (`xcode-select --install`); full Xcode isn't required.

```bash
git clone https://github.com/amarsakore/BudsControl.git
cd BudsControl
./build.sh
open build/BudsControl.app
```

To start it at login, turn on **Launch at login** in Buds Control's settings.

## Usage

Click the earbuds icon in the menu bar. The ••• menu has **Settings…**: **General** has launch at login,
switching between this Mac and your phone, the menu bar and notifications, updates and developer options;
**Shortcuts** has the global shortcuts; **Setup** has the buds' own settings.

### Command line

The app binary also works as a small CLI, handy for scripts and debugging:

```bash
open build/BudsControl.app --args --cli anc       # or: transparency, off, smart, max, moderate, mild, status
open build/BudsControl.app --args --cli bass=3    # also: eq=<id>, lowlatency=on, switch=bassBoost,off, prompt=5
open build/BudsControl.app --args --watch 30      # log everything the buds send for 30 s
```

Running the binary directly from a terminal also works, but that terminal app then needs Bluetooth
permission.

## How it works

The buds expose a HeyMelody control service ("enco link") over classic Bluetooth RFCOMM (channel 15 on
the Buds 4). Buds Control opens it with IOBluetooth and exchanges small frames:

```
AA <len> 00 00 <command, 16-bit LE> <seq> <payload length, 16-bit LE> <payload…>
```

`<len>` counts the bytes after it and is a LEB128 varint: one byte for most frames, more for long ones
such as the multipoint device list. Replies use the request command with the high bit set
(`0x0106` → `0x8106`).

| Command | Purpose |
|---|---|
| `0x0100` | hello; the reply is the buds' command list, a bitmap (bit 3 gestures, 8 noise control, 57 prompt volume…) |
| `0x0103` | product ID (Buds 4 = `065414`) |
| `0x0105` | firmware: `deviceType,versionType,version` triples (Buds 4: `126.126.105`) |
| `0x0106` | battery: `(id, level \| 0x80 if charging)` pairs; 1 left, 2 right, 3 case |
| `0x0109` | wear status |
| `0x010C [01 01]` | noise mode → bitmask |
| `0x0112` | paired devices (multipoint) |
| `0x0205 [count, ids…]` | subscribe to pushes (battery, wear, noise mode and paired devices), kept to the ones `0x0200` offers |
| `0x0204` | push from the buds; first byte is the subscription type |
| `0x0108` / `0x0401 [count (side context gesture action)…]` | read / set touch gestures (several in one message); context `01` music, `06` during a call |
| `0x010D [n ids…]` / `0x0403 [id on]` | read / set on-off features: `04` auto play/pause, `06` low latency, `09` clear voices, `0B` Golden Sound, `1B` 3D audio, `1C` smart volume, `1D` bass boost |
| `0x0503 [n (id value)…]` | push from the buds when a feature switch changes |
| `0x0124` / `0x041B [FB 05 level]` | read / set the bass boost level (−5…+5) |
| `0x0130` / `0x0427 [level]` | read / set the prompt volume (1…10) |
| `0x0500`, `0x050C`, `0x051C`, `0x051D` | requests from the buds (time, and three about the phone app), answered as HeyMelody does |
| `0x0200` | which push types the buds offer (`04` = fit check result) |
| `0x0405 [01 \| 00]` | start / stop the fit check; result pushed as `04 (side result)…`: 1 good, 0 average, 6 poor |
| `0x0115` | the Golden Sound hearing profile stored on the buds (12 values, id and name) |
| `0x010F` / `0x0406 [id]` | read / set the EQ preset |
| `0x0504 [id]` | push from the buds when the EQ preset changes |
| `0x0122 [01 05]` / `0x0418 [02 …]` | list / rewrite custom EQs (bands as Hz + gain) |
| `0x0400 [01 \| 00]` | start / stop the find-my-earbuds sound |
| `0x0404 [01 01 <mask>]` | set noise mode |

On the Buds 4, mask bit 0 is off, bit 1 is ANC, bit 2 is transparency, bit 4 is max, bit 5 is moderate, bit 6 is mild,
bit 7 is smart and bit 11 is adaptive. The buds report some modes with a different bit than the one used to
set them (transparency comes back as bit 8, off as bit 3), and the layout differs between models; the
device catalog has each model's.

### Adding a brand

Each brand's protocol lives in its own driver, so support for other earbuds can be added without
touching the rest of the app:

- `Sources/BudsDriver.swift` is the base class and the list of drivers. A driver says which Bluetooth
  devices are its own and which channel to open, reads the buds' state and changes their settings.
- `Sources/BudsModel.swift` is the state every brand shares: battery, noise modes, EQ, gestures and so on.
  The app shows a control only for what a driver reports, so a first version can be battery and noise control.
- `Sources/BasicDriver.swift` is the smallest driver, for every brand without one of its own.
- `Sources/Brands/` has the other brands. `BrandDriver.swift` holds what they share, such as finding the buds,
  sending one request at a time, and equalizers and gestures; each driver starts with its frame layout and
  where the protocol facts come from. `GaiaDriver.swift` is the framing of Qualcomm's chips, which several
  brands use.
- `Sources/OppoDriver.swift` is the OnePlus, OPPO and realme driver, with its protocol in
  `Sources/OppoProtocol.swift` and its models in `Sources/OppoDevices.swift`.

Connecting, switching between the Mac and a phone, saved EQ presets and remembered settings are in
`Sources/BudsController.swift` and work the same for every brand.

## Credits

### Contributors

Thank you to everyone who has improved Buds Control:

- **Lohith Srikar** ([@lsrik19](https://github.com/lsrik19)): macOS 14 Sonoma and 15 Sequoia support, with
  fallbacks for the Liquid Glass effects ([#2](https://github.com/amarsakore/BudsControl/pull/2)); parsing
  of long messages from the buds and fixes for the Settings window ([#7](https://github.com/amarsakore/BudsControl/pull/7));
  steadier EQ switching and live EQ updates from the buds ([#11](https://github.com/amarsakore/BudsControl/pull/11));
  an end to reconnect storms after failed writes ([#16](https://github.com/amarsakore/BudsControl/pull/16))
- **Bhanu** ([@WinShell-Bhanu](https://github.com/WinShell-Bhanu)): OnePlus Buds Pro 3 compatibility, with their
  separate noise-mode layout and extra service lookup ([#3](https://github.com/amarsakore/BudsControl/pull/3))
- **Karina** ([@krnya](https://github.com/krnya)): realme Buds Air 5 noise control
  ([#15](https://github.com/amarsakore/BudsControl/pull/15)) and a developer packet log that stays in memory
  ([#14](https://github.com/amarsakore/BudsControl/pull/14))
- **Vikas Yadav** ([@Vikas1712](https://github.com/Vikas1712)): switching the buds between this Mac and a phone
  ([#18](https://github.com/amarsakore/BudsControl/pull/18)), the menu bar battery percentage and low-battery
  notification ([#19](https://github.com/amarsakore/BudsControl/pull/19)), and the update checker
  ([#20](https://github.com/amarsakore/BudsControl/pull/20))
- **Artsem Kniazeu** ([@artsemkniazeu](https://github.com/artsemkniazeu)): single tap, slide and call gestures
  ([#27](https://github.com/amarsakore/BudsControl/pull/27)), the case's last battery level after the lid
  closes ([#25](https://github.com/amarsakore/BudsControl/pull/25)), and selectors that take clicks across
  each whole segment, with fewer redraws ([#24](https://github.com/amarsakore/BudsControl/pull/24))

Pull requests are welcome, especially fixes from people who own earbuds of the other brands.

### Protocol references

- The per-model noise-mode bit layouts and the RFCOMM framing come from the
  [`oppo-pods` plugin](https://github.com/noctalia-dev/community-plugins/tree/main/oppo-pods)
  for Noctalia by osp54 (MIT License, Copyright (c) 2026 osp54).
- Push subscriptions, wear status and multipoint commands were documented by the OPPO headphones support in
  [Gadgetbridge](https://codeberg.org/Freeyourgadget/Gadgetbridge).
- EQ, feature-switch and gesture command details come from the HeyMelody RFCOMM port in
  [RawS-Music](https://github.com/QFDY-GZC/RawS-Music) (Apache License 2.0).
- The [QuickBuds](https://github.com/spizganed/QuickBuds) protocol notes by spizganed (`docs/OPPO-PROTOCOL.md`)
  describe the fit check, Golden Sound, the push types the buds offer, the command list bitmap, the requests
  the buds make, the feature switches (3D audio, bass boost, auto play/pause, smart volume, clear voices),
  the bass level, prompt volume, firmware version, the product-ID colour ranges and looking a model up by its
  name first. The names and EQ presets of 23 models (`Sources/DeviceCatalogExtra.swift`) come from its
  model list. QuickBuds is GPL-3.0; Buds Control uses these facts only, none of its code.
- [kusznier/buds4](https://github.com/kusznier/buds4) and [OpenBuds](https://github.com/Yashasewi/openbuds)
  confirmed the Buds 4 commands.

The drivers for other brands rest on what these projects worked out and documented:

| Brand | Project | Licence |
|---|---|---|
| Samsung | [GalaxyBudsClient](https://github.com/timschneeb/GalaxyBudsClient) by timschneeb | GPL-3.0 |
| Sony | [SonyHeadphonesClient](https://github.com/mos9527/SonyHeadphonesClient) by mos9527, Amr Satrio and others, and the [original](https://github.com/Plutoberth/SonyHeadphonesClient) by Plutoberth and others | MIT |
| Soundcore | [OpenSCQ30](https://github.com/Oppzippy/OpenSCQ30) by Oppzippy | GPL-3.0 |
| Huawei, Honor | [OpenFreebuds](https://github.com/melianmiko/OpenFreebuds) by melianmiko | GPL-3.0 |
| Nothing, CMF | [omarchy-nothing-ear](https://github.com/r-witz/omarchy-nothing-ear) by Raphaël Witz; [ear-web](https://github.com/radiance-project/ear-web) by Radiance Project | MIT; AGPL-3.0 |
| Xiaomi, Redmi | [redmi-buds-linux](https://github.com/creeperkafasi/redmi-buds-linux) by Deniz Tunç | MIT |
| Bose | [bosectl](https://github.com/aaronsb/bosectl) by Aaron Bockelie | MIT |
| Sennheiser | [momentumctl](https://codeberg.org/galen/momentumctl) by Galen Abell; [sennheiser-desktop-client](https://github.com/Oein/sennheiser-desktop-client) by Oein | MIT; none stated |
| boAt | [Boat-hearables-desktop](https://github.com/jaydeeppatil23/Boat-hearables-desktop) by jaydeeppatil23 | GPL-3.0 |
| Jabra, JBL, EarFun, SOUNDPEATS, Moondrop, 1MORE, UGREEN, Baseus, and parts of the above | [Gadgetbridge](https://codeberg.org/Freeyourgadget/Gadgetbridge) and its contributors | AGPL-3.0 |

No code was copied from any of these projects; Buds Control is an independent Swift implementation.
The device catalog (`Sources/DeviceCatalog.swift`, generated by `tools/generate_catalog.py`) is
derived from the RawS-Music and oppo-pods data; see [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

## Related projects

Other open-source apps for these earbuds, and for other brands:

- [QuickBuds](https://github.com/spizganed/QuickBuds): OnePlus, OPPO, realme, DIZO and Soundcore earbuds on
  Android, Windows, Linux and macOS, with the most complete protocol write-up
- [BudsControl for Windows and Linux](https://github.com/pacceka-buddha/BudsControl): a cross-platform port of
  this app
- [OpenBuds](https://github.com/Yashasewi/openbuds): a macOS menu bar app and Chrome web app for the OnePlus Buds 4
- [MacMelody](https://github.com/Omraj09/MacMelody): another macOS menu bar app for OnePlus, OPPO and realme
- [EncoDeck](https://github.com/TIANLI0/EncoDeck): a Windows control centre for several brands
- [OpenSCQ30](https://github.com/Oppzippy/OpenSCQ30) (Soundcore), [GalaxyBudsClient](https://github.com/timschneeb/GalaxyBudsClient)
  (Samsung), [LibrePods](https://github.com/librepods-org/librepods) (AirPods) and
  [Gadgetbridge](https://codeberg.org/Freeyourgadget/Gadgetbridge) (many wearables, Android)

## Disclaimer

Buds Control is an unofficial project and isn't affiliated with, endorsed by, or supported by Apple or any
of the earbud makers named here. Their names are trademarks of their respective owners. Use at your own risk.

## License

[MIT](LICENSE)
