<p align="center"><img src="docs/images/icon.png" width="128" alt="Amplura icon: sound bars that form the letter A"></p>

<h1 align="center">Amplura</h1>

<p align="center"><b>The ultimate audio suite for your Mac.</b><br>
A mixer for every app, a clean booster, studio effects, and full control of your earbuds.<br>
One menu bar app instead of three. Free and open source.</p>

<p align="center">
<a href="../../releases/latest"><img src="https://img.shields.io/github/v/release/amarsakore/Amplura?label=release&color=5b4bf0" alt="Latest release"></a>
<a href="../../releases"><img src="https://img.shields.io/github/downloads/amarsakore/Amplura/total?color=5b4bf0" alt="Downloads"></a>
<img src="https://img.shields.io/badge/macOS-14.2%2B-5b4bf0" alt="macOS 14.2 or later">
<img src="https://img.shields.io/badge/Apple%20silicon%20%2B%20Intel-universal-5b4bf0" alt="Apple silicon and Intel">
<img src="https://img.shields.io/badge/Swift-no%20dependencies-5b4bf0" alt="Swift, no dependencies">
<a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-5b4bf0" alt="MIT licence"></a>
</p>

<p align="center">
<a href="../../releases/latest"><b>Download</b></a> ·
<a href="#features">Features</a> ·
<a href="#how-it-compares">Compare</a> ·
<a href="#works-with">Works with</a> ·
<a href="#under-the-hood">Under the hood</a> ·
<a href="#install">Install</a> ·
<a href="#credits">Credits</a>
</p>

<p align="center"><picture>
<source media="(prefers-color-scheme: light)" srcset="docs/images/hero-light.jpg">
<img src="docs/images/hero.jpg" alt="Amplura in both sizes: the small panel with volume, outputs and noise control, and the full one with a mixer for every app, effects and the earbuds">
</picture></p>

<p align="center"><sub>The app's own interface, drawn with simulated devices. One click on ↔ turns the small panel into the full one.</sub></p>

## Everything you hear, in one place

macOS gives you one volume slider. Earbud makers give you a phone app. Sound utilities stop where your earbuds begin.
Amplura does all of it, from one icon in the menu bar:

| | |
|---|---|
| 🎚 **Mix** | Every app gets its own volume, mute, output and effects |
| 🚀 **Boost** | Up to 4× the level, with a look-ahead limiter that keeps peaks from distorting |
| 🎛 **Shape** | 10-band equalizer, thousands of headphone profiles, crossfeed, even volume, Audio Units |
| 🎧 **Control** | Noise control, battery, gestures and more, as your pair allows: AirPods and 24 other brands |
| ⚡️ **Automate** | Quick configs, global shortcuts, links for scripts, switching between Mac and phone |
| 🪶 **Stay light** | A 5 MB download, 13 MB of memory after it starts and next to no CPU at rest. [How](#light-on-your-mac) |

> [!NOTE]
> **Why “Amplura”?** *Ampl*ify + *pura*, Latin for *pure*. It began as a sound booster with one rule: louder must still
> sound clean. That rule now covers the whole chain, so whatever you turn up is limited at −1 dBFS, and whatever you
> don't touch isn't processed at all. The icon is the same idea: sound bars that rise into an **A**.

## Features

### Small when you need a second, full when you need it all

The small panel has what you reach for daily. It follows what's connected, and shows only what that pair can do.

<p align="center"><picture>
<source media="(prefers-color-scheme: light)" srcset="docs/images/compact-light.jpg">
<img src="docs/images/compact.jpg" alt="The small panel with OnePlus Buds 4, AirPods Pro, Galaxy Buds2 Pro, Sony WH-1000XM3, two pairs at once, and the speakers of the Mac">
</picture></p>

### A real mixer

- **Each app's own volume**, mute and level meter, with your favourites always in the list
- **Each app's own output:** music on the speakers, the call in your ears
- **Output groups:** play on several outputs at once, kept within 3 ms of each other in our test on two
- **Microphone and alerts** in the same list, and which app is using the microphone right now
- **Calls come first:** if you like, other apps step back when a call starts and return when it ends
- **Every output your Mac has:** speakers, headphones, TVs, monitors, AirPlay once macOS is connected to it, and virtual
  devices such as BlackHole, Zoom's or a Multi-Output Device. One switch hides the virtual ones
- **A volume for outputs without one**, such as many TVs and monitors, with shortcuts that work where the keyboard's volume
  keys don't
- **Record** the whole Mac or a single app, as it plays, to an audio file
- **Mute for** a while, and an app comes back by itself

### Effects for one app, or for everything

<p align="center"><picture>
<source media="(prefers-color-scheme: light)" srcset="docs/images/effects-light.jpg">
<img src="docs/images/effects.jpg" alt="The full panel with the effects of one app open: extra loud, equalizer, even volume and stereo width" width="620">
</picture></p>

| Effect | What it does |
|---|---|
| **Booster** | 125 to 200% for an output or an app, one click on or off |
| **Extra loud** | 2×, 3× or 4× for an app that plays too quietly |
| **Equalizer** | 10 bands, 23 presets, and your own by name |
| **Headphone EQ** | Corrects your headphones' own sound, from the [AutoEq](https://github.com/jaakkopasanen/AutoEq) collection or a file |
| **Even volume** | Softens loud parts and lifts quiet ones, for films at night and uneven podcasts |
| **Full sound** | Brings back the bass that ears lose at low volume |
| **Crossfeed** | Headphones sound more like speakers, and tire you less |
| **Stereo width, balance, pan** | From mono to extra wide, and to either side |
| **Audio Units** | Any AU effect on your Mac, with its own window, in a process of its own |

### Your earbuds, without the phone app

- **Noise control** in one click: Off, Transparency and ANC, with the levels your model has
- **Battery** for left, right and case, with a ring around the menu bar icon and an alert when it's low. A bud that's in
  the case says so, and the ring counts the one you're using
- **Their own equalizer:** built-in presets and custom ones, with 3 to 10 bands
- **Two pairs at once**, side by side. The controls follow the one that plays
- **Mac to phone and back:** *Release to phone* hands them over, *Use on this Mac* brings them back, by click, shortcut
  or on its own
- **Gestures:** what each tap, hold and slide does, which modes a hold goes through, or all of them off
- **Extras** where the pair has them: low latency, 3D audio, bass boost, smart volume, auto pause, dual connection, ear
  tip fit check, Golden Sound, find my earbuds

### Made to be left alone

- **Quick configs** save how everything sounds now. Start one by click, by shortcut, when an output connects or when an
  app opens
- **Your own output order:** when something connects or leaves, the Mac plays on the first one you listed
- **Global shortcuts** for the panel, the output and its volume, the microphone, the playing app and every noise mode. No
  Accessibility access
- **Links** for Shortcuts, Raycast and scripts, such as `amplura://volume/Spotify/50`
- **Native:** SwiftUI and Liquid Glass on macOS 26 and later, plain materials before that, light and dark

<details>
<summary><b>See every settings page</b></summary>

<br>

<p align="center"><picture>
<source media="(prefers-color-scheme: light)" srcset="docs/images/settings-app-light.jpg">
<img src="docs/images/settings-app.jpg" alt="The six pages about the app and its sound: General, Volume and Calls, Outputs, Quick Configs, Shortcuts and Advanced">
</picture></p>
<p align="center"><picture>
<source media="(prefers-color-scheme: light)" srcset="docs/images/settings-earbuds-light.jpg">
<img src="docs/images/settings-earbuds.jpg" alt="The six pages about the earbuds: the pair itself, Gestures, Mac and Phone, Battery and Alerts, Shortcuts and Developer">
</picture></p>

</details>

## How it compares

There are excellent sound apps for the Mac. As far as we know, none of them combines
a per-app mixer with the controls of earbuds from many brands.

| | **Amplura 3.1** | SoundSource 6.3 | eqMac 1.9 | Boom 3D 3.0 | FineTune 1.9 | AirBuddy 3 |
|---|:---:|:---:|:---:|:---:|:---:|:---:|
| **Price** | **Free, MIT** | Paid, free trial | Free; Pro from $3 a month or $40 once | Paid, 15-day trial | Free, GPL-3.0 | $20 |
| Each app's volume | ✅ | ✅ | Pro | ✅ | ✅ | – |
| Each app on its own output | ✅ | ✅ | – | – | ✅ | – |
| Effects for a single app | ✅ | ✅ | – | – | Equalizer | – |
| Louder than 100% | ✅ | ✅ | ✅ | ✅ | ✅ | – |
| Headphone correction | ✅ | ✅ | ✅ | – | ✅ | – |
| Audio Units | ✅ | ✅ | Pro | – | – | – |
| Several outputs at once | ✅ | ✅ | macOS's own | – | ✅ | – |
| Recording | ✅ | – | planned | – | – | – |
| AirPods noise control | ✅ ¹ | – | – | – | – | ✅ |
| Noise control on other brands | ✅ 20+ brands ¹ | – | – | – | – | – |
| Needs macOS | 14.2 | 15 | 10.13 | 12 | 15 | 14 |

<sub>– means the maker's own page doesn't list it. Checked on 20 December 2026 against the pages of
[SoundSource](https://rogueamoeba.com/soundsource/), [eqMac](https://eqmac.app/),
[Boom 3D](https://www.globaldelight.com/boom/) ([App Store](https://apps.apple.com/app/id1233048948)),
[FineTune](https://github.com/ronitsingh10/FineTune) and [AirBuddy](https://airbuddy.app/)
([headsets](https://support.airbuddy.app/articles/which-headsets-are-supported-by-airbuddy/)).
Something out of date? [Tell us](../../issues/new/choose).<br>
¹ See [what has been tested on real hardware](#works-with).</sub>

## Works with

**Any sound output** your Mac has, and earbuds and headphones of every brand:

| | Earbuds and headphones | What you get | Tested |
|---|---|---|---|
| **1** | **OnePlus, Oppo, Realme:** 128 models and variants | Everything the model has | **Real hardware:** OnePlus Buds 4 and Buds Pro 3, Realme Buds T500 Pro and T310 |
| **2** | **Samsung:** Galaxy Buds, from the first ones to Buds4 Pro | Noise control, presets, auto pause, fit check, find | Galaxy Buds Pro on real hardware, the rest with recordings |
| **3** | **AirPods,** all generations | Noise control with Adaptive, press and hold, ear detection, battery | Simulated only; **owners wanted** |
| **4** | **20 more brands,** listed below | The brand's own controls, as each model answers for them | Recordings and simulated devices; **owners wanted** |
| **5** | **Anything else** with Bluetooth audio | Battery, sound output, switching to your phone | The basics were tried on OnePlus Buds 4 |

| Brand | Models | Controls, besides battery |
|---|---|---|
| **AirPods** | AirPods, AirPods Pro, AirPods Max | noise control, Adaptive, what press and hold does, ear detection |
| **Samsung** | Galaxy Buds, from the first ones to Buds4 Pro | noise control, presets, auto pause, fit check, find |
| **Sony** | WF, WH and WI models, LinkBuds, ULT Wear | noise control, presets and custom EQ, auto pause, smart volume |
| **Soundcore** | about 35 Life, Liberty, Space, Sport and P models | noise control, presets and 8-band custom EQ |
| **Huawei, Honor** | FreeBuds, FreeClip, FreeLace Pro, Honor Earbuds | noise control with levels, presets, low latency, auto pause |
| **Nothing, CMF** | Ear, CMF Buds, Headphone (1), CMF Headphone Pro | noise control with levels, presets and 3-band custom EQ, bass, spatial audio, low latency, auto pause, gestures, find |
| **Xiaomi, Redmi, Poco** | Buds models that use Xiaomi Earbuds | noise control with levels, presets, low latency, auto pause, gestures, find |
| **Bose** | QuietComfort, QC Ultra, QC35, Noise Cancelling 700 | noise control, 3-band EQ, auto pause |
| **Sennheiser** | Momentum 4, Momentum True Wireless 4, Accentum, HDB 630; Momentum 3 (noise control only) | noise control, presets and 5-band custom EQ, bass boost, auto pause |
| **Boat** | Airdopes and others with a Bluetrum chip | presets, low latency, spatial audio, find |
| **JBL** | Tune Buds 2, Tune Flex 2 | noise control, low latency, find |
| **Jabra** | Evolve 65, Evolve2 55 and 65 | noise cancelling, presets and 5-band custom EQ |
| **Others** | EarFun, SoundPeats, Moondrop Space Travel, 1More SonoFlow, Ugreen HiTune Max5c, Baseus Bowie MC1 | depends on the model: noise control, EQ, low latency |

> [!IMPORTANT]
> **What's been on real hardware:** OnePlus Buds 4 and Buds Pro 3, Realme Buds T500 Pro and T310, and Samsung Galaxy Buds
> Pro, plus a fix made from a real pair of Realme Buds Air 5. Everything else was built from documented protocols, or for
> AirPods from what macOS itself offers, and tested against recordings and simulated devices. If you own one,
> [a device report](../../issues/new/choose) helps everyone with the same pair.

- A control appears only after your pair has answered for it. If its own controls don't answer, it gets the basics
  within a few seconds. The phone app may be holding them: close it, then choose **Reconnect** in the ••• menu.
- For AirPods, Conversation Awareness, Personalized Volume and Spatial Audio stay in System Settings. Amplura uses only
  what macOS lets an app reach.
- Boat uses several chip makers and only one of them is understood, so most Boat models get the basics.

Full list: [docs/SUPPORTED_DEVICES.md](docs/SUPPORTED_DEVICES.md).

## Under the hood

About 18,000 lines of Swift, built with one shell script. No Xcode project, no packages, no background helper and **no
audio driver to install**.

### The sound path

```mermaid
flowchart LR
    A1["Spotify"] --> T1["Process tap"]
    A2["Safari"] --> T2["Process tap"]
    T1 --> C1["Filters · level · even volume<br>crossfeed · width · Audio Units"]
    T2 --> C2["Filters · level · even volume<br>crossfeed · width · Audio Units"]
    C1 --> R1["Lock-free ring<br>+ resampler"]
    C2 --> R2["Lock-free ring<br>+ resampler"]
    R1 --> B["Output bus<br>mix · output effects · limiter −1 dBFS"]
    R2 --> B
    B --> O(("Earbuds<br>speakers<br>screen"))
    A3["Apps you don't change"] -- "untouched by Amplura" --> O
```

- **Core Audio process taps** (macOS 14.2) instead of a virtual device: nothing to install, and your sound settings stay
  as they are.
- **Untouched means untouched.** An app you haven't changed isn't tapped, has no delay and costs nothing. When nothing
  plays, the sound engine stops.
- **Fails safe.** A tap mutes the original only while Amplura reads it. If the app quits or crashes, macOS plays the
  normal sound by itself.
- **Two clocks, no drift.** Every output runs on its own clock, so a resampler behind a lock-free ring keeps them
  together. In a group, the quicker outputs wait for the slowest.
- **Look-ahead limiter** at −1 dBFS on everything that's turned up.

### The earbuds' path

```mermaid
flowchart LR
    UI["SwiftUI panel<br>settings · shortcuts"] --> C["BudsController<br>link · reconnect · hand-over · two pairs"]
    C --> D{"BudsDriver<br>20 drivers + basics"}
    D -- "state" --> C
    C <--> R["RFCOMM<br>IOBluetooth"]
    C <--> L["GATT<br>CoreBluetooth LE"]
    C <--> M["macOS<br>AirPods"]
    R <--> B(("Earbuds or<br>headphones"))
    L <--> B
    M <--> B
```

- **Capability gating:** the interface is drawn from what the pair has reported, never from a model list alone.
- **Transport:** 17 drivers speak over classic RFCOMM, 2 over Bluetooth LE and 1 through macOS. Frames are reassembled
  from a byte stream, checked, and resynchronised after garbage.
- **Recovery:** back-off after failed opens, a 3 s reply watchdog, adoption of channels macOS reopens after sleep, and a
  fallback to the basics for pairs that stay silent.

### Measured

On a MacBook Pro with M1 Pro, 20 December 2026:

| | |
|---|---|
| One app's volume changed | 1.4% of one core |
| Effects on everything the Mac plays | 1.1 to 1.2% of one core |
| One app on two outputs | 1.5% of one core |
| At rest, with earbuds connected and the panel closed | 0.04% of one core |
| Memory after it starts | 13 MB |
| Memory after the small panel was used and closed | 21 MB |
| App size, for both Apple silicon and Intel | 14 MB, a 5 MB download |

### Light on your Mac

Something that's always in the menu bar shouldn't be felt. Amplura has no driver, no background helper and no bundled
frameworks. The sound engine runs only while there's sound to change, and the level meters only while you look at them.

**How 3.1 brought the memory down.** Version 3.0 grew to more than 70 MB once its windows had been opened. Most of that
was the interface, kept after you closed it. To measure each step alone, the app's real code ran with simulated devices,
without Bluetooth and the sound engine, while a script opened and closed the panel and every page of Settings four times:

| Step | After starting | After heavy use |
|---|---:|---:|
| Version 3.0.0 | 27 MB | 81 MB |
| **Hand memory out sparingly.** macOS's allocator has a mode that gives freed memory back instead of keeping it | 22 MB | 54 MB |
| **Let go of what's closed.** The panel's contents go 20 seconds after it closes, those of Settings at once | 22 MB | 47 MB |
| **Build nothing in advance.** AppKit starts the app, the panel is made when the pointer reaches the icon, and Settings are a window that exists only while it's open | **12 MB** | **40 MB** |

What's left after heavy use is macOS's own: symbols it has drawn and tables about its own classes, which it keeps for as long
as an app runs. It doesn't grow: after three times as much use it was 39 MB. Nothing was cut for this. Every feature, every
animation and the sound itself are the same, and the sound engine passes the same checks at the same CPU cost.

### Tested

For 3.1.0, the app's real code ran against simulated Bluetooth devices, and its sound engine against real sound:

| Check | Result |
|---|---|
| Earbuds: connecting, hand-over, two pairs, AirPods, ten other models, a bud in the case, refused and silent channels | 506 checks passed |
| Sound engine, measuring what comes out of the Mac | 41 checks passed |
| Mixer, settings, virtual devices and the panel's behaviour | 114 checks passed |
| Every mix of earbud features and panel states, drawn and searched for gaps and cut-off text | 18,480 drawings, 0 wrong |

| Read more | |
|---|---|
| [Architecture](docs/ARCHITECTURE.md) | The sound engine, the interface, connection states, hand-over, storage |
| [Protocols](docs/PROTOCOLS.md) | Services, frame layouts, checksums and commands for every brand |
| [Supported devices](docs/SUPPORTED_DEVICES.md) | All models, and what each was tested with |
| [Contributing](CONTRIBUTING.md) | Building, adding a brand, device reports, licensing rules |
| [Changelog](CHANGELOG.md) | Every version |

## Install

1. Download `Amplura.zip` from the [latest release](../../releases/latest) and unzip it.
2. Move **Amplura** to your Applications folder and open it.
3. The app isn't notarized by Apple, so the first launch is blocked. Open
   **System Settings › Privacy & Security**, scroll down and click **Open Anyway**.
4. Allow Bluetooth for your earbuds' controls. The first time you change an app's sound, macOS also asks for
   **System Audio Recording**: that's how Amplura gets hold of the sound to change it.

Needs macOS 14.2 or later, on Apple silicon or Intel. Pair earbuds in System Settings first.

| macOS | |
|---|---|
| 26 and later | Everything, with Liquid Glass |
| 14.2 to 15 | Everything, with blurred panels instead of Liquid Glass. The look was checked, but the app hasn't run on a Mac with these versions yet: [tell us how it goes](../../issues/new/choose) |
| 14.0 and 14.1 | [Buds Control 2.0.1](../../releases/tag/v2.0.1), for earbuds only. macOS added what the mixer needs in 14.2 |

> [!TIP]
> **Coming from Buds Control?** This is its next version, with everything it did and the whole sound side on top. Your
> equalizers, shortcuts and options are copied on the first launch. Once you're happy, quit Buds Control and delete it, so
> the two don't compete for your earbuds.

<details>
<summary><b>Build from source</b></summary>

<br>

Needs Apple's Command Line Tools (`xcode-select --install`); full Xcode isn't required.

```bash
git clone https://github.com/amarsakore/Amplura.git
cd Amplura
./build.sh
open build/Amplura.app
```

</details>

## Scripts and the command line

```bash
open "amplura://config/Evening"      # start a quick config
open "amplura://output/Studio%20Display"
open "amplura://volume/50"           # the Mac, or volume/Spotify/50 for one app
open "amplura://mute/Spotify"        # or just mute
open "amplura://panel"
```

The app binary is also a small tool for earbuds, handy for debugging. Quit the app first, since the buds take one control
connection at a time, and allow Bluetooth for your terminal when macOS asks:

```bash
Amplura=/Applications/Amplura.app/Contents/MacOS/Amplura
$Amplura --cli status        # what the buds report, with every message sent and received
$Amplura --cli anc           # or transparency, off, smart, max, moderate, mild
$Amplura --cli eq=0          # also lowlatency=on, bass=3, prompt=5, switch=bassBoost,off
$Amplura --watch 30          # log everything the buds send for 30 s
```

## Privacy

No account, no analytics, no server. Sound is processed on your Mac and never leaves it; recordings are made only when you
press Record. Amplura goes online for two things: GitHub, to look for a new version once a day (you can turn that off), and the
AutoEq collection on GitHub, when you search for a headphone profile.

## Credits

Amplura is better because of the people who sent code, tested on their own earbuds and reported what went wrong.
**Thank you.**

- **Lohith Srikar** ([@lsrik19](https://github.com/lsrik19)): macOS 14 and 15 support
  ([#2](https://github.com/amarsakore/Amplura/pull/2)), parsing of long messages and Settings window fixes
  ([#7](https://github.com/amarsakore/Amplura/pull/7)), steadier and live EQ switching, tested on Realme Buds T500
  Pro and T310 ([#11](https://github.com/amarsakore/Amplura/pull/11)), and an end to reconnect storms
  ([#16](https://github.com/amarsakore/Amplura/pull/16))
- **Bhanu** ([@WinShell-Bhanu](https://github.com/WinShell-Bhanu)): OnePlus Buds Pro 3 compatibility
  ([#3](https://github.com/amarsakore/Amplura/pull/3))
- **Karina** ([@krnya](https://github.com/krnya)): Realme Buds Air 5 noise control
  ([#15](https://github.com/amarsakore/Amplura/pull/15)) and a packet log that stays in memory
  ([#14](https://github.com/amarsakore/Amplura/pull/14))
- **Vikas Yadav** ([@Vikas1712](https://github.com/Vikas1712)): switching between the Mac and a phone, first tested on
  OnePlus Buds Pro 3 ([#17](https://github.com/amarsakore/Amplura/pull/17),
  [#18](https://github.com/amarsakore/Amplura/pull/18)), the menu bar percentage and low-battery notification
  ([#19](https://github.com/amarsakore/Amplura/pull/19)), and the update checker
  ([#20](https://github.com/amarsakore/Amplura/pull/20))
- **Artsem Kniazeu** ([@artsemkniazeu](https://github.com/artsemkniazeu)): single tap, slide and call gestures
  ([#27](https://github.com/amarsakore/Amplura/pull/27)), the case's last battery level
  ([#25](https://github.com/amarsakore/Amplura/pull/25)), selectors without dead spots
  ([#24](https://github.com/amarsakore/Amplura/pull/24)), and dual connection and the modes touch & hold switches
  between ([#37](https://github.com/amarsakore/Amplura/pull/37))

Licences and sources of the documentation this app was built from are in
[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

## Disclaimer

Amplura is an unofficial project and isn't affiliated with, endorsed by, or supported by Apple, any of the earbud makers,
or the makers of the other apps named here. Their names are trademarks of their respective owners. Use at your own risk.

## License

[MIT](LICENSE)
