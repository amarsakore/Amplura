<p align="center"><img src="docs/icon.png" width="112" alt="Buds Control icon"></p>

<h1 align="center">Buds Control</h1>

<p align="center"><b>The universal Mac menu bar app for earbuds and headphones.</b><br>
Noise control, battery, equalizer, gestures and phone switching, for every brand, without the phone app.</p>

<p align="center">
<a href="../../releases/latest"><img src="https://img.shields.io/github/v/release/amarsakore/BudsControl?label=release&color=2f6bea" alt="Latest release"></a>
<a href="../../releases"><img src="https://img.shields.io/github/downloads/amarsakore/BudsControl/total?color=2f6bea" alt="Downloads"></a>
<img src="https://img.shields.io/badge/macOS-14%2B-2f6bea" alt="macOS 14 or later">
<img src="https://img.shields.io/badge/Apple%20silicon%20%2B%20Intel-universal-2f6bea" alt="Apple silicon and Intel">
<img src="https://img.shields.io/badge/Swift-no%20dependencies-2f6bea" alt="Swift, no dependencies">
<a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-2f6bea" alt="MIT licence"></a>
</p>

<p align="center">
<a href="../../releases/latest"><b>Download</b></a> ·
<a href="#works-with">Works with</a> ·
<a href="#under-the-hood">Under the hood</a> ·
<a href="docs/PROTOCOLS.md">Protocols</a> ·
<a href="CONTRIBUTING.md">Contributing</a> ·
<a href="#credits">Credits</a>
</p>

<p align="center"><img src="docs/hero.png" alt="Buds Control showing OnePlus Buds 4, Sony WH-1000XM3, Nothing Ear (2) and Samsung Galaxy Buds2 Pro"></p>

<p align="center"><sub>The app's own interface, drawn with simulated devices. Each pair gets only the controls it has.</sub></p>

## Features

- **Noise control** in one click: Off, Transparency and Noise Cancellation, with the levels your model has.
- **Battery** for left, right and case, or one level for headphones, with a ring around the menu bar icon,
  an optional percentage beside it and a low-battery notification.
- **Equalizer:** built-in presets, and your own with 3 to 10 band sliders. Name them, and add as many as you like.
- **Switch to your phone and back:** *Release to phone* hands the audio over and *Use on this Mac* brings it
  back, by click, by shortcut, or on its own.
- **Gestures:** choose what each tap, hold and slide does and which noise modes a hold goes through, or stop them all
  with one button.
- **Extras** where the buds have them: low latency, 3D audio, bass boost, smart volume, auto pause, dual connection, ear
  tip fit check, Golden Sound and find my earbuds.
- **Global shortcuts** with an on-screen display. No Accessibility permission needed.
- **Earbuds or headphones:** icons, wording and battery follow what's connected, and with several pairs you pick
  which one the app shows.
- **Private:** no account, no analytics. The app goes online only to check GitHub for updates, when you ask or
  turn on the daily check.
- **Native:** SwiftUI, with Liquid Glass on macOS 26 and plain materials on macOS 14 and 15.

## Works with

| | Earbuds and headphones | What you get | Tested |
|---|---|---|---|
| **1** | **OnePlus, OPPO, realme:** 128 models and variants | Everything the model has | **Thoroughly, on real hardware** |
| **2** | **17 more brands:** Samsung, Sony, Soundcore, Huawei/Honor, Nothing/CMF, Xiaomi/Redmi, Bose, Sennheiser, boAt, JBL, Jabra, EarFun, SOUNDPEATS, Moondrop, 1MORE, UGREEN, Baseus | The brand's own controls, as each model answers for them | With recordings and simulated devices; **owners wanted** |
| **3** | **Any other Bluetooth earbuds or headphones** | Battery, sound output, switching to your phone | The basics were tried on OnePlus Buds 4 |

### OnePlus, OPPO and realme

They share one protocol (HeyMelody and realme Link), and this is the most thoroughly tested part of the app:

- **Real hardware:** OnePlus Buds 4, OnePlus Buds Pro 3, realme Buds T500 Pro and realme Buds T310, by the maintainer
  and contributors, plus a fix made from a real pair of realme Buds Air 5. No one has reported on a pair of OPPO Enco
  yet, so if you own one, [say how it goes](../../issues/new/choose).
- **Simulation:** 2,000 randomized sessions of 150 steps each, changing settings, dropping out, handing over, going
  silent and sending garbage, with everything sent and shown compared with the previous version's.

### Other brands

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

> [!NOTE]
> These brands have **not been tested on real hardware yet**. They were built from the documented protocols of the
> projects in the [credits](#credits). If you have one of these, please
> [open a device report](../../issues/new/choose) and say what works and what doesn't.

- A control appears only after your pair has answered for it. If its own controls don't answer, it gets the basics
  within a few seconds. The phone app may be holding them: close it, then choose **Reconnect** in the ••• menu.
- Handing over on its own when the Mac falls silent needs buds that say whether the phone is connected, which only the
  OnePlus, OPPO and realme ones do. Release to phone and Use on this Mac work with any pair.
- boAt uses several chip makers and only one of them is understood, so most boAt models get the basics.

Full list: [docs/SUPPORTED_DEVICES.md](docs/SUPPORTED_DEVICES.md).

## Install

1. Download `BudsControl.zip` from the [latest release](../../releases/latest) and unzip it.
2. Move **Buds Control** to your Applications folder and open it.
3. The app isn't notarized by Apple, so the first launch is blocked. Open
   **System Settings › Privacy & Security**, scroll down and click **Open Anyway**.
4. Allow Bluetooth access when asked.

Pair the earbuds in System Settings first. Needs macOS 14 (Sonoma) or later, on Apple silicon or Intel.

<details>
<summary><b>Build from source</b></summary>

<br>

Needs Apple's Command Line Tools (`xcode-select --install`); full Xcode isn't required.

```bash
git clone https://github.com/amarsakore/BudsControl.git
cd BudsControl
./build.sh
open build/BudsControl.app
```

</details>

## Usage

Click the earbuds icon in the menu bar. The ⌄ button opens the equalizer, low latency, find, gestures and Release to
phone. The ••• menu has Reconnect, your other pairs, updates and **Settings…**:

- **General:** launch at login, switching between this Mac and your phone, menu bar, notifications and updates.
- **Shortcuts:** global keys for each noise mode and for switching devices.
- **Setup:** the pair's own settings, such as sound, fit check and what each gesture does.
- **Developer** (off by default): a live packet log, and raw commands on OnePlus, OPPO and realme buds.

<p align="center"><img src="docs/settings.png" width="860" alt="The General and Setup tabs of the settings window, with OnePlus Buds 4"></p>

The app binary is also a small command-line tool, handy for scripts and debugging. Quit the menu bar app first, since
the buds take one control connection at a time, and allow Bluetooth for your terminal when macOS asks:

```bash
BudsControl=/Applications/BudsControl.app/Contents/MacOS/BudsControl
$BudsControl --cli status        # what the buds report, with every message sent and received
$BudsControl --cli anc           # or transparency, off, smart, max, moderate, mild
$BudsControl --cli eq=0          # also lowlatency=on, bass=3, prompt=5, switch=bassBoost,off
$BudsControl --watch 30          # log everything the buds send for 30 s
```

## Under the hood

About 11,000 lines of Swift, built with `swiftc` from one shell script: no Xcode project, no packages, no background
helper. The controller handles everything that's the same for every pair; a driver per protocol handles the rest.

```mermaid
flowchart LR
    UI["SwiftUI<br>popover · settings · shortcuts"] --> C["BudsController<br>link · reconnect · hand-over · saved EQs"]
    C --> D{{"BudsDriver<br>19 protocol drivers + basics"}}
    D -- BudsState --> C
    C -- "@Published state" --> UI
    C <--> R["RFCOMM<br>IOBluetooth"]
    C <--> L["GATT<br>CoreBluetooth LE"]
    C --> A["CoreAudio<br>sound output"]
    R <--> B(("Earbuds or<br>headphones"))
    L <--> B
```

- **Discovery:** a pair is matched by the control service it advertises first, then by name. Speakers, phones and
  computers are left out by Bluetooth device class.
- **Capability gating:** the interface is drawn from what the pair has reported, never from a model list alone.
- **Transport:** 17 drivers speak over classic RFCOMM and 2 over Bluetooth LE. Frames are reassembled from a byte
  stream, checked, and resynchronised after garbage.
- **Recovery:** back-off after failed opens, a 3 s reply watchdog, adoption of channels macOS reopens after sleep, and a
  fallback to the basics for pairs that stay silent.

| Read more | |
|---|---|
| [Architecture](docs/ARCHITECTURE.md) | Layers, connection states, timings, fallback, device hand-over, storage |
| [Protocols](docs/PROTOCOLS.md) | Services, frame layouts, checksums and commands for every brand |
| [Supported devices](docs/SUPPORTED_DEVICES.md) | All models, and what each was tested with |
| [Contributing](CONTRIBUTING.md) | Building, adding a brand, device reports, licensing rules |
| [Changelog](CHANGELOG.md) | Every version |

## Credits

Buds Control stands on the work of people who took earbuds apart byte by byte and wrote down what they found. **Thank you.**

### Contributors

- **Lohith Srikar** ([@lsrik19](https://github.com/lsrik19)): macOS 14 and 15 support
  ([#2](https://github.com/amarsakore/BudsControl/pull/2)), parsing of long messages and Settings window fixes
  ([#7](https://github.com/amarsakore/BudsControl/pull/7)), steadier and live EQ switching, tested on realme Buds T500
  Pro and T310 ([#11](https://github.com/amarsakore/BudsControl/pull/11)), and an end to reconnect storms
  ([#16](https://github.com/amarsakore/BudsControl/pull/16))
- **Bhanu** ([@WinShell-Bhanu](https://github.com/WinShell-Bhanu)): OnePlus Buds Pro 3 compatibility
  ([#3](https://github.com/amarsakore/BudsControl/pull/3))
- **Karina** ([@krnya](https://github.com/krnya)): realme Buds Air 5 noise control
  ([#15](https://github.com/amarsakore/BudsControl/pull/15)) and a packet log that stays in memory
  ([#14](https://github.com/amarsakore/BudsControl/pull/14))
- **Vikas Yadav** ([@Vikas1712](https://github.com/Vikas1712)): switching between the Mac and a phone, first tested on
  OnePlus Buds Pro 3 ([#17](https://github.com/amarsakore/BudsControl/pull/17),
  [#18](https://github.com/amarsakore/BudsControl/pull/18)), the menu bar percentage and low-battery notification
  ([#19](https://github.com/amarsakore/BudsControl/pull/19)), and the update checker
  ([#20](https://github.com/amarsakore/BudsControl/pull/20))
- **Artsem Kniazeu** ([@artsemkniazeu](https://github.com/artsemkniazeu)): single tap, slide and call gestures
  ([#27](https://github.com/amarsakore/BudsControl/pull/27)), the case's last battery level
  ([#25](https://github.com/amarsakore/BudsControl/pull/25)), selectors without dead spots
  ([#24](https://github.com/amarsakore/BudsControl/pull/24)), and dual connection and the modes touch & hold switches
  between ([#37](https://github.com/amarsakore/BudsControl/pull/37))

### Protocol research

| Used for | Project | Licence |
|---|---|---|
| OnePlus, OPPO, realme: framing, noise-mode layouts | [oppo-pods](https://github.com/noctalia-dev/community-plugins/tree/main/oppo-pods) for Noctalia, by osp54 | MIT |
| OnePlus, OPPO, realme: model profiles, EQ, switches, gestures | [RawS-Music](https://github.com/QFDY-GZC/RawS-Music) by QFDY-GZC | Apache-2.0 |
| OnePlus, OPPO, realme: fit check, Golden Sound, pushes, requests from the buds, 23 models | [QuickBuds](https://github.com/spizganed/QuickBuds) by spizganed | GPL-3.0 |
| OnePlus Buds 4: confirmed commands | [buds4](https://github.com/kusznier/buds4) by kusznier; [OpenBuds](https://github.com/Yashasewi/openbuds) by Yashasewi | none stated; GPL-3.0 |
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
| Battery on any brand | [Google Fast Pair](https://developers.google.com/nearby/fast-pair/specifications/extensions/messagestream) message stream specification | public documentation |

Buds Control is an independent Swift implementation: it uses the facts these projects documented, and none of their
code. The OnePlus, OPPO and realme device catalog is derived from RawS-Music, oppo-pods and QuickBuds data. Licence
texts and details are in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

### Related projects

- [QuickBuds](https://github.com/spizganed/QuickBuds): OnePlus, OPPO, realme, DIZO and Soundcore on Android, Windows,
  Linux and macOS, with the most complete protocol write-up
- [BudsControl for Windows and Linux](https://github.com/pacceka-buddha/BudsControl): a cross-platform port of this app
- [OpenBuds](https://github.com/Yashasewi/openbuds): a macOS menu bar app and Chrome web app for the OnePlus Buds 4
- [MacMelody](https://github.com/Omraj09/MacMelody): another macOS menu bar app for OnePlus, OPPO and realme
- [EncoDeck](https://github.com/TIANLI0/EncoDeck): a Windows control centre for several brands
- [LibrePods](https://github.com/librepods-org/librepods): AirPods features on other platforms
- [Gadgetbridge](https://codeberg.org/Freeyourgadget/Gadgetbridge): many wearables, on Android

## Disclaimer

Buds Control is an unofficial project and isn't affiliated with, endorsed by, or supported by Apple or any of the
earbud makers named here. Their names are trademarks of their respective owners. Use at your own risk.

## License

[MIT](LICENSE)
