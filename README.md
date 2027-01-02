<p align="center"><img src="docs/images/icon.png" width="128" alt="Amplura icon: sound bars that form the letter A"></p>

<h1 align="center">Amplura</h1>

<p align="center"><b>The ultimate audio suite for your Mac.</b><br>
Change the volume of each app, make things louder, add effects, and control your earbuds.<br>
All in one menu bar app. Free and open source.</p>

<p align="center">
<a href="../../releases/latest"><img src="https://img.shields.io/github/v/release/amarsakore/Amplura?label=release&color=5b4bf0" alt="Latest release"></a>
<a href="../../releases"><img src="https://img.shields.io/github/downloads/amarsakore/Amplura/total?color=5b4bf0" alt="Downloads"></a>
<img src="https://img.shields.io/badge/macOS-14.2%2B-5b4bf0" alt="macOS 14.2 or later">
<img src="https://img.shields.io/badge/Apple%20silicon%20%2B%20Intel-universal-5b4bf0" alt="Apple silicon and Intel">
<img src="https://img.shields.io/badge/Swift-no%20dependencies-5b4bf0" alt="Swift, no dependencies">
<a href="LICENSE"><img src="https://img.shields.io/badge/license-GPL--3.0-5b4bf0" alt="GPL-3.0 licence"></a>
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

<p align="center">
  <a href="https://buymeacoffee.com/amarsakore"><img src="https://img.shields.io/badge/Buy%20me%20a%20coffee-worldwide-FFDD00?style=for-the-badge&logo=buymeacoffee&logoColor=white" alt="Buy me a coffee, from any country"></a>
  <a href="https://github.com/amarsakore/amarsakore#amplura"><img src="https://img.shields.io/badge/Donate-UPI%2C%20India-0B7A3E?style=for-the-badge" alt="Donate by UPI, from India"></a>
  <a href="https://github.com/sponsors/amarsakore"><img src="https://img.shields.io/badge/Sponsor-on%20GitHub-EA4AAA?style=for-the-badge&logo=githubsponsors&logoColor=white" alt="Sponsor on GitHub, once or every month"></a>
</p>

<p align="center"><picture>
<source media="(prefers-color-scheme: light)" srcset="docs/images/hero-light.jpg">
<img src="docs/images/hero.jpg" alt="Amplura in both sizes: the small panel with volume, outputs, an output group and noise control, and the full one with a mixer for every app, 3D Sound and the earbuds">
</picture></p>

<p align="center"><sub>The small panel and the full panel. Click ↔ to switch between them. The pictures show the real app with simulated devices.</sub></p>

## Everything you hear, in one place

macOS has one volume slider for all apps. To control your earbuds, you need the maker's app on your phone. Amplura gives
you both in one place, from an icon in the menu bar:

| | |
|---|---|
| 🎚 **Mix** | Set the volume, output and effects of each app separately |
| 🚀 **Boost** | Play a quiet app at up to 4 times its normal level. A limiter keeps loud moments from distorting |
| 🎛 **Shape** | A 10-band equalizer, 3D sound for headphones, corrections for thousands of headphones, and more effects |
| 🎧 **Control** | Noise control, battery, gestures and more for AirPods and 24 other brands. What you see depends on your model |
| ⚡️ **Automate** | Save your setups, use keyboard shortcuts, and move your earbuds between Mac and phone |
| 🪶 **Stay light** | A 5 MB download that uses 13 MB of memory after it starts, and almost no processor time when idle. [How](#light-on-your-mac) |

> [!NOTE]
> **Why “Amplura”?** *Amplify* + *pura*, Latin for *pure*. It began as a sound booster with one rule: louder must still
> sound clean. The rule still holds. A limiter keeps everything you turn up from distorting, and apps you don't change
> aren't processed at all. The icon shows the same idea: sound bars that form the letter **A**.

> [!TIP]
> **On Windows?** Try [Amplura for Windows](https://github.com/Saurabh1616/Amplura-Windows), an unofficial port by
> [@Saurabh1616](https://github.com/Saurabh1616). It's an early version and a separate project, so please report its
> problems [there](https://github.com/Saurabh1616/Amplura-Windows/issues).

## Features

### Two sizes: a small panel and a full one

The small panel has what you use every day: the volume, your outputs and output groups, and the earbuds that are
connected, with only the controls that model has. Click ↔ for the full panel, with every app, the effects and all earbud
controls.

<p align="center"><picture>
<source media="(prefers-color-scheme: light)" srcset="docs/images/compact-light.jpg">
<img src="docs/images/compact.jpg" alt="The small panel with OnePlus Buds 4, AirPods Pro, Galaxy Buds2 Pro, Sony WH-1000XM3, two pairs at once, and the speakers of the Mac">
</picture></p>

### A mixer for your Mac

- **A volume for each app**, with its own mute button and level meter. Your favourite apps always stay in the list
- **An output for each app:** for example, music on the speakers and the call in your earbuds
- **If an app's output isn't connected,** the app plays on the Mac's output. When the output is back, the app returns to it
  by itself
- **Several outputs at once:** group outputs to play the same sound on all of them. In our test, two outputs stayed
  within 3 ms of each other
- **Microphone and alert sounds:** set their volume and device in the same list, and see which app is using the
  microphone
- **Quieter during calls:** if you turn this on, other apps get quieter when a call starts and go back to normal when it
  ends
- **All your outputs in one list:** speakers, headphones, TVs, monitors, and virtual devices such as BlackHole or
  Zoom's. You can hide the virtual ones. AirPlay devices appear once your Mac is connected to them
- **Disconnect a Bluetooth device** from the Mac with a click, without opening the Mac's Bluetooth settings
- **Volume for USB devices, TVs and monitors:** for many of them, the Mac's own volume does nothing. Amplura adds a volume
  slider, shortcuts you can set for it, and, if you turn it on, the [volume keys on your keyboard](#allow-the-volume-keys)
- **Recording:** save the sound of the whole Mac, or of one app, to an audio file
- **Timed mute:** silence an app or the whole Mac for 30 seconds to 10 minutes. The sound comes back by itself
- **Without opening the panel:** right-click the menu bar icon to mute the Mac, change the output or start a quick config.
  If you turn it on in Settings, you can also scroll on the icon to change the volume, and mute with a middle click

### Effects for one app or for all sound

<p align="center"><picture>
<source media="(prefers-color-scheme: light)" srcset="docs/images/effects-light.jpg">
<img src="docs/images/effects.jpg" alt="The full panel with the effects of one app open: extra loud, equalizer, 3D sound, even volume and stereo width" width="620">
</picture></p>

| Effect | What it does |
|---|---|
| **Booster** | Makes the Mac output louder with one click. You choose how much: 125, 150, 175 or 200% |
| **Extra loud** | Plays an app that's too quiet at 2, 3 or 4 times its normal level, from its row button or Effects |
| **Equalizer** | 10 bands and 23 presets. You can save your own presets too |
| **Headphone EQ** | Corrects the sound of your headphones, with a profile for your model from the [AutoEq](https://github.com/jaakkopasanen/AutoEq) collection or from a file |
| **Even volume** | Makes loud parts quieter and quiet parts louder. Useful for films at night, or podcasts where one person is quieter |
| **Fuller sound at low volume** | Adds bass and treble when you listen quietly, because ears hear less of them then |
| **Crossfeed** | Mixes a little of the left and right sound together, so headphones sound more like speakers and are less tiring |
| **3D Sound** | For headphones and earbuds. The sound seems to come from seven speakers around you instead of from inside your head. Choose Natural or Light, no room, a room or a hall, and how much bass. If your earbuds have their own 3D audio, only one of the two is on at a time |
| **Stereo width** | Makes the sound narrower, down to mono, or wider |
| **Balance and pan** | Moves the sound to the left or right |
| **Audio Units** | Uses any Audio Unit (AU) effect installed on your Mac, with its own window |

### Your earbuds, without the phone app

- **Noise control:** switch between Off, Transparency and ANC (noise cancelling), and choose its strength if your model
  has levels
- **Battery** of the left bud, the right bud and the case. The menu bar icon shows it as a ring, and you get a message
  when it's low. If one bud is in the case, it says “In case”, and the ring shows the bud you're using
- **Equalizer of the earbuds:** their built-in presets and your own, with 3 to 10 bands depending on the model
- **Two pairs at once:** both show side by side, and the controls are for the pair that's playing
- **Mac to phone and back:** *Release to phone* hands the earbuds to your phone, and *Use on this Mac* brings them back.
  You can also use a shortcut, or let it happen automatically
- **Gestures:** choose what taps, holds and slides do, and which noise modes a long press switches between. You can also
  turn all gestures off
- **More, if your model has it:** low latency, 3D audio, bass boost, smart volume, pausing when you take a bud out,
  connecting to two devices, an ear tip fit test, Golden Sound (tunes the sound to your hearing), and a sound to find
  lost earbuds

### Set it up once

- **Quick configs:** save your current outputs, volumes and effects, and bring them back later with a click or a
  shortcut. A config can also start by itself when you connect an output or open an app
- **Your order of outputs:** put your outputs in the order you prefer. When you connect or disconnect one, the Mac
  switches to the first one on your list that's connected
- **Keyboard shortcuts that work in every app:** open the panel, change the output or its volume, mute the microphone,
  change the volume of the app that's playing, or switch the noise mode. They don't need Accessibility access
- **Three icon sets for your earbuds:** Amplura's own, the ones macOS shows for AirPods, or simple shapes that suit
  any brand. Choose one in *Settings › General*
- **Links for Shortcuts, Raycast and scripts:** for example, `amplura://volume/Spotify/50` sets Spotify to 50%
- **Made for macOS:** written in Swift, with Liquid Glass on macOS 26 and later and blurred panels on older versions. It
  follows light and dark mode

<details>
<summary><b>See all settings pages</b></summary>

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

There are excellent sound apps for the Mac. As far as we know, no other one has both a volume for each app and controls
for earbuds from many brands.

| | **Amplura 3.6** | SoundSource 6.3 | eqMac 1.9 | Boom 3D 3.0 | FineTune 1.9 | AirBuddy 3 |
|---|:---:|:---:|:---:|:---:|:---:|:---:|
| **Price** | **Free, open source** | Paid, free trial | Free; Pro from $3 a month or $40 once | Paid, 15-day trial | Free, GPL-3.0 | $20 |
| Each app's volume | ✅ | ✅ | Pro | ✅ | ✅ | – |
| Each app on its own output | ✅ | ✅ | – | – | ✅ | – |
| Effects for a single app | ✅ | ✅ | – | – | Equalizer | – |
| Louder than 100% | ✅ | ✅ | ✅ | ✅ | ✅ | – |
| Headphone correction | ✅ | ✅ | ✅ | – | ✅ | – |
| Audio Units | ✅ | ✅ | Pro | – | – | – |
| Several outputs at once | ✅ | ✅ | through macOS | – | ✅ | – |
| Recording | ✅ | – | planned | – | – | – |
| AirPods noise control | ✅ ¹ | – | – | – | – | ✅ |
| Noise control on other brands | ✅ 20+ brands ¹ | – | – | – | – | – |
| Needs macOS | 14.2 | 15 | 10.13 | 12 | 15 | 14 |

<sub>– means we didn't find it on the maker's page. Checked on 20 December 2026 on the pages of
[SoundSource](https://rogueamoeba.com/soundsource/), [eqMac](https://eqmac.app/),
[Boom 3D](https://www.globaldelight.com/boom/) ([App Store](https://apps.apple.com/app/id1233048948)),
[FineTune](https://github.com/ronitsingh10/FineTune) and [AirBuddy](https://airbuddy.app/)
([headsets](https://support.airbuddy.app/articles/which-headsets-are-supported-by-airbuddy/)).
Something out of date? [Tell us](../../issues/new/choose).<br>
¹ See [what has been tested on real hardware](#works-with).</sub>

## Works with

Amplura works with **every sound output** your Mac has, and with earbuds and headphones of every brand. How much you can
control depends on the brand:

| | Earbuds and headphones | What you can control | How it was tested |
|---|---|---|---|
| **1** | **OnePlus, Oppo, Realme:** 128 models and variants | Everything Amplura can do, if the model has it | **Real hardware:** OnePlus Buds 4 and Buds Pro 3, Realme Buds T500 Pro and T310 |
| **2** | **Samsung:** Galaxy Buds, from the first ones to Buds4 Pro | Noise control, presets, auto pause, fit test, find my earbuds | Galaxy Buds Pro on real hardware, the others with recorded messages |
| **3** | **AirPods,** all generations | Noise control with Adaptive, press and hold, ear detection, battery | Only with simulated AirPods. **If you own a pair, please tell us how it works** |
| **4** | **20 more brands,** listed below | Depends on the brand and model | Only with recorded messages and simulated devices. **If you own a pair, please tell us how it works** |
| **5** | **Any other** Bluetooth earbuds or headphones | Battery, sound output, switching to your phone | Tried on OnePlus Buds 4 |

| Brand | Models | Controls, besides battery |
|---|---|---|
| **AirPods** | AirPods, AirPods Pro, AirPods Max | noise control, Adaptive, what press and hold does, ear detection |
| **Samsung** | Galaxy Buds, from the first ones to Buds4 Pro | noise control, presets, auto pause, fit test, find my earbuds |
| **Sony** | WF, WH and WI models, LinkBuds, ULT Wear | noise control, presets and custom EQ, auto pause, smart volume |
| **Soundcore** | about 35 Life, Liberty, Space, Sport and P models | noise control, presets and 8-band custom EQ |
| **Huawei, Honor** | FreeBuds, FreeClip, FreeLace Pro, Honor Earbuds | noise control with levels, presets, low latency, auto pause |
| **Nothing, CMF** | Ear, CMF Buds, Headphone (1), CMF Headphone Pro | noise control with levels, presets and 3-band custom EQ, bass, spatial audio, low latency, auto pause, gestures, find my earbuds |
| **Xiaomi, Redmi, Poco** | Buds models that use Xiaomi Earbuds | noise control with levels, presets, low latency, auto pause, gestures, find my earbuds |
| **Bose** | QuietComfort, QC Ultra, QC35, Noise Cancelling 700 | noise control, 3-band EQ, auto pause |
| **Sennheiser** | Momentum 4, Momentum True Wireless 4, Accentum, HDB 630; Momentum 3 (noise control only) | noise control, presets and 5-band custom EQ, bass boost, auto pause |
| **Boat** | Airdopes and others with a Bluetrum chip | presets, low latency, spatial audio, find my earbuds |
| **JBL** | Tune Buds 2, Tune Flex 2 | noise control, low latency, find my earbuds |
| **Jabra** | Evolve 65, Evolve2 55 and 65 | noise cancelling, presets and 5-band custom EQ |
| **Others** | EarFun, SoundPeats, Moondrop Space Travel, 1More SonoFlow, Ugreen HiTune Max5c, Baseus Bowie MC1 | depends on the model: noise control, EQ, low latency |

> [!IMPORTANT]
> **Tested on real hardware:** OnePlus Buds 4 and Buds Pro 3, Realme Buds T500 Pro and T310, and Samsung Galaxy Buds
> Pro. An owner of Realme Buds Air 5 also helped to fix their noise control. All other models were built from public
> descriptions of how they work, and tested only with recorded messages and simulated devices. If you own one of them,
> [tell us how it works](../../issues/new/choose). It helps everyone with the same model.

- Amplura shows a control only after your earbuds confirm that they have it. If they don't answer, you get only battery,
  sound output and switching to your phone. This often happens when the maker's app on your phone is connected to them.
  Close that app, then choose **Reconnect** in the ••• menu.
- For AirPods, you can change Conversation Awareness, Personalized Volume and Spatial Audio only in System Settings,
  because macOS doesn't let other apps change them.
- Boat uses chips from several makers. Amplura supports one of them so far, so most Boat models get only battery, sound
  output and switching to your phone.

Full list: [docs/SUPPORTED_DEVICES.md](docs/SUPPORTED_DEVICES.md).

## Under the hood

This part is for developers and the curious. Amplura is about 18,000 lines of Swift, built with one shell script. It
uses no Xcode project, no packages and no background helper, and there's **no audio driver to install**.

### The sound path

```mermaid
flowchart LR
    A1["Spotify"] --> T1["Process tap"]
    A2["Safari"] --> T2["Process tap"]
    T1 --> C1["3D · filters · level · even volume<br>crossfeed · width · Audio Units"]
    T2 --> C2["3D · filters · level · even volume<br>crossfeed · width · Audio Units"]
    C1 --> R1["Lock-free ring<br>+ resampler"]
    C2 --> R2["Lock-free ring<br>+ resampler"]
    R1 --> B["Output bus<br>mix · output effects · limiter −1 dBFS"]
    R2 --> B
    B --> O(("Earbuds<br>speakers<br>screen"))
    A3["Apps you don't change"] -- "untouched by Amplura" --> O
```

- **No audio driver.** Amplura uses *process taps*, a feature of macOS 14.2 and later that lets an app receive the sound
  of another app. Your sound settings stay as they are.
- **Apps you don't change aren't touched.** Their sound goes straight to the output, with no delay and no extra work.
  When nothing plays, the sound engine stops.
- **If Amplura quits or crashes, normal sound comes back by itself.** macOS silences an app's original sound only while
  Amplura is receiving it.
- **Outputs stay in sync.** Every device plays at a slightly different speed, so Amplura keeps adjusting the sound to
  match. In a group, outputs with a shorter delay wait for the one with the longest.
- **A limiter prevents distortion.** It looks a moment ahead and keeps everything you turn up below −1 dBFS.
- **3D Sound uses Apple's own audio engine.** The stereo sound is spread over seven speakers placed like a 7.1 system,
  and each is heard from its direction through Apple's model of the head and ears (HRTF). The bass stays out of it, as a
  subwoofer's would. It's shown only for headphones and earbuds, because speakers can't give each ear its own sound.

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

- **You see only what your pair has.** The controls come from what the earbuds report, not just from a list of models.
- **Connection:** 17 drivers use classic Bluetooth (RFCOMM), 2 use Bluetooth LE and 1 goes through macOS. Every message
  is checked, and damaged ones are skipped.
- **Reconnecting:** if a connection fails, Amplura tries again with longer and longer pauses. It notices within a few
  seconds when earbuds stop answering, and picks up the connection again after your Mac wakes from sleep.

### Measured

On a MacBook Pro with M1 Pro, 20 and 21 December 2026:

| | Processor (one core) |
|---|---:|
| Idle, with earbuds connected and the panel closed | 0.1% |
| Changing the volume of one app | 1.4% |
| Effects on all the sound of the Mac | 1.1 to 1.2% |
| Playing one app on two outputs | 1.5% |
| 3D Sound, in addition (measured on its own) | 0.2 to 0.9% |

| | Size |
|---|---:|
| Download | 5 MB |
| Installed, for Apple silicon and Intel | 14 MB |
| Memory after starting | 12 MB |
| Memory after using the small panel and closing it | 21 MB |

### Light on your Mac

Amplura runs all day, so it should use as little of your Mac as possible. The sound engine runs only while there's sound
to change, and the level meters only while you look at them.

**How version 3.1 uses less memory.** Version 3.0 could grow to more than 70 MB once you had opened the panel and
Settings, mostly because closed windows stayed in memory. Version 3.1 changes three things:

| What changed | After starting | After heavy use |
|---|---:|---:|
| Version 3.0, for comparison | 27 MB | 81 MB |
| **1. Unused memory goes back to macOS.** macOS can do this for an app right away, instead of keeping it ready for later. Amplura now uses that mode | 22 MB | 54 MB |
| **2. Closed windows are cleared.** The contents of the panel are removed 20 seconds after it closes, those of Settings immediately | 22 MB | 47 MB |
| **3. Windows are created only when you need them.** The panel is made when the pointer reaches the menu bar icon, and Settings when you open them | **12 MB** | **40 MB** |

Each row includes the changes above it. To measure them, a script opened and closed the panel and every settings page
four times. It ran the app's real code with simulated devices, but without Bluetooth and the sound engine.

The memory left after heavy use belongs to macOS itself, for example the symbols it has drawn. It stays until the app
quits, but it doesn't keep growing: after three times as much use, it was 39 MB. No feature was removed to save memory,
and the sound engine needs no more processor time than before.

### Tested

Version 3.7.2 was tested with simulated Bluetooth and USB devices. Its connection to earbuds is the same as in 3.5.0, which was
also tested on real OnePlus Buds 4. Its sound engine was last tested with real sound in 3.4.0. Since then, 3.7.2 changed how
it switches between outputs and how a sound starts, which was tested with simulated outputs only:

| What was tested | Result |
|---|---|
| Earbuds: connecting, switching to the phone, two pairs, AirPods, ten other models, one bud in the case, and earbuds that don't answer | 506 checks passed |
| Sound engine: measuring the sound that comes out of the Mac | 41 checks passed |
| Mixer: volumes, outputs, groups, virtual devices, effects, calls, links and quick configs | 77 checks passed |
| 3D Sound: which outputs count as headphones, and only one 3D at a time | 20 checks passed |
| Version 3.5.0 on real OnePlus Buds 4: disconnecting them from the Mac, staying away, and connecting again | 3 checks passed |
| Version 3.4.0 on real OnePlus Buds 4: connecting, noise control, only one 3D at a time, and switching to the phone and back | 27 checks passed |
| Version 3.2.0 on real OnePlus Buds 4: switching between Amplura's 3D and the earbuds' own | 13 checks passed |
| Layout: the earbud controls in every combination, searched for gaps and cut-off text | 18,480 pictures, 0 problems |
| Fixes in 3.2.1: messages to the earbuds, broken values from plug-ins, saved settings, groups, timed mutes and updating | 65 checks passed |
| Fixes in 3.2.2: messages from the earbuds, updating, shortcuts, permissions and links | 25 checks passed |
| Fixes in 3.2.3: quick configs, switching outputs, headphone profiles and earbuds of other brands | 17 checks passed |
| Boost and Extra loud as one control in 3.3.0 | 7 checks passed |
| Fixes in 3.3.1: loudness after the update, output groups, outputs that fail, recording, 3D Sound, timed mutes and quick configs | 110 checks passed |
| Updating in 3.3.2: checking from the menu, updates that fail, and permissions that stay | 30 checks passed |
| New and fixed in 3.4.0: shortcuts, recording, Escape, resetting, the menu bar icon, and earbuds that come back by themselves | 58 checks passed |
| New in 3.5.0: disconnecting a device from the Mac, and the menus for it | 21 checks passed |
| New in 3.6.0 and 3.6.1: every icon of the three sets, their size, and switching between them while the app runs | 23 checks passed |
| New and fixed in 3.7.0 and 3.7.1: Amplura's own volume for USB devices, the keyboard's volume keys and allowing them, and the scroll bar | 63 checks passed |
| Fixed in 3.7.2: no loud moment when switching outputs, starting to play, muting, plugging in, waking up, in groups and with outputs that fail | 192 checks passed |

| Read more | |
|---|---|
| [Architecture](docs/ARCHITECTURE.md) | How the sound engine, the interface and the connection to earbuds work |
| [Protocols](docs/PROTOCOLS.md) | How to talk to the earbuds of each brand |
| [Supported devices](docs/SUPPORTED_DEVICES.md) | All models, and how each was tested |
| [Contributing](CONTRIBUTING.md) | How to report your earbuds, build the app or add a brand |
| [Changelog](CHANGELOG.md) | What changed in each version |

## Install

1. Download `Amplura.zip` from the [latest release](../../releases/latest) and unzip it.
2. Move **Amplura** to your Applications folder and open it.
3. macOS blocks the first launch, because the app isn't notarized by Apple. Open **System Settings › Privacy &
   Security**, scroll down and click **Open Anyway**.
4. Allow Bluetooth, so Amplura can control your earbuds. The first time you change the sound of an app, macOS also asks
   for **System Audio Recording**. Amplura needs it to change the sound of other apps.

You need macOS 14.2 or later, on Apple silicon or Intel. Connect your earbuds in System Settings › Bluetooth first.

| Your macOS | What you get |
|---|---|
| 26 and later | Everything, with Liquid Glass |
| 14.2 to 15 | Everything, with blurred panels instead of Liquid Glass. Amplura hasn't been tried on a Mac with these versions yet, so [tell us how it goes](../../issues/new/choose) |
| 14.0 and 14.1 | [Buds Control 2.0.1](../../releases/tag/v2.0.1), which only controls earbuds. The mixer needs macOS 14.2 |

> [!TIP]
> **Coming from Buds Control?** Amplura is its new version. It does everything Buds Control did and adds the mixer and
> effects. Your equalizers, shortcuts and options are copied when you first open it. Then quit Buds Control and delete
> it: earbuds accept only one of the two apps at a time.

<details>
<summary><b>Build from source</b></summary>

<br>

You need Apple's Command Line Tools (`xcode-select --install`). You don't need Xcode itself.

```bash
git clone https://github.com/amarsakore/Amplura.git
cd Amplura
./build.sh
open build/Amplura.app
```

</details>

## Scripts and the command line

You can control Amplura with links, from Shortcuts, Raycast or the Terminal:

```bash
open "amplura://config/Evening"           # start the quick config "Evening"
open "amplura://output/Studio%20Display"  # play on this output
open "amplura://volume/50"                # set the Mac to 50%
open "amplura://volume/Spotify/50"        # set Spotify to 50%
open "amplura://mute"                     # mute or unmute the Mac
open "amplura://mute/Spotify"             # mute or unmute Spotify
open "amplura://panel"                    # show or hide the panel
```

You can also control your earbuds from the Terminal, which helps to find out why something doesn't work. Quit Amplura
first, because earbuds accept only one control connection at a time. Allow Bluetooth for the Terminal when macOS asks.

```bash
Amplura=/Applications/Amplura.app/Contents/MacOS/Amplura
$Amplura --cli status        # show what the earbuds report, and every message
$Amplura --cli anc           # turn on ANC; also: transparency, off, smart, max, moderate, mild
$Amplura --cli eq=0          # choose a preset; also: lowlatency=on, bass=3, prompt=5, switch=bassBoost,off
$Amplura --watch 30          # show everything the earbuds send for 30 seconds
```

## Allow the volume keys

Only needed if you want the keyboard's volume keys to work on USB devices, TVs and monitors that macOS has no volume for.
Switch them on in *Settings › Volume and Calls*, then click **Allow**. It opens the page in System Settings, which depends on
your macOS:

| Your macOS | What to do there |
|---|---|
| 27.3 and later | Under **System & App Protection Override**, click **+**, choose Amplura, then **Override System Protections**. Confirm each item and enter your password |
| 27.0 to 27.2 | Switch on Amplura under **Device Control and Data Access** |
| 26 and earlier | Switch on Amplura under **Accessibility** |

macOS has no smaller permission for taking a key, so it lists everything an app could do with this one. Amplura only uses the
volume keys, and only while the Mac plays on such a device. macOS 27.3 also shows an icon in the menu bar while an app uses
it. Without the permission, everything else in Amplura works.

If you clicked *Choose Apps* on macOS 27.3, remove Amplura from the list with **−** and add it again.

## Privacy

Amplura has no account, no analytics and no server. Sound is processed on your Mac and never leaves it, and nothing is
recorded unless you press Record. Amplura goes online only for two things:

- **GitHub:** to look for a new version once a day, which you can turn off, and to download it if you say yes.
- **AutoEq on GitHub:** to get headphone profiles, only when you search for one.

## Credits

Amplura is better because of the people who sent code, tested it on their own earbuds and reported problems.
**Thank you.**

- **Lohith Srikar** ([@lsrik19](https://github.com/lsrik19)): macOS 14 and 15 support
  ([#2](https://github.com/amarsakore/Amplura/pull/2)), reading long messages from the earbuds and Settings window fixes
  ([#7](https://github.com/amarsakore/Amplura/pull/7)), more reliable equalizer switching, tested on Realme Buds T500
  Pro and T310 ([#11](https://github.com/amarsakore/Amplura/pull/11)), and a fix for earbuds that kept reconnecting
  ([#16](https://github.com/amarsakore/Amplura/pull/16))
- **Bhanu** ([@WinShell-Bhanu](https://github.com/WinShell-Bhanu)): OnePlus Buds Pro 3 compatibility
  ([#3](https://github.com/amarsakore/Amplura/pull/3))
- **Karina** ([@krnya](https://github.com/krnya)): Realme Buds Air 5 noise control
  ([#15](https://github.com/amarsakore/Amplura/pull/15)) and a message log that's never saved to disk
  ([#14](https://github.com/amarsakore/Amplura/pull/14))
- **Vikas Yadav** ([@Vikas1712](https://github.com/Vikas1712)): switching between the Mac and a phone, first tested on
  OnePlus Buds Pro 3 ([#17](https://github.com/amarsakore/Amplura/pull/17),
  [#18](https://github.com/amarsakore/Amplura/pull/18)), the battery percentage in the menu bar and the low-battery
  notification ([#19](https://github.com/amarsakore/Amplura/pull/19)), and the update checker
  ([#20](https://github.com/amarsakore/Amplura/pull/20))
- **Artsem Kniazeu** ([@artsemkniazeu](https://github.com/artsemkniazeu)): single tap, slide and call gestures
  ([#27](https://github.com/amarsakore/Amplura/pull/27)), the case's last battery level
  ([#25](https://github.com/amarsakore/Amplura/pull/25)), buttons that react wherever you click them
  ([#24](https://github.com/amarsakore/Amplura/pull/24)), connecting to two devices and choosing the noise modes for
  touch & hold ([#37](https://github.com/amarsakore/Amplura/pull/37)), fixes for sound glitches, reconnect loops and
  extra wakeups ([#45](https://github.com/amarsakore/Amplura/pull/45)), and 3D Sound for headphones
  ([#46](https://github.com/amarsakore/Amplura/pull/46))

The sources this app was built from, and their licences, are in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

## Disclaimer

Amplura is an unofficial project and isn't affiliated with, endorsed by, or supported by Apple, any of the earbud
makers, or the makers of the other apps named here. Their names are trademarks of their respective owners. Use at your
own risk.

## License

Copyright © 2026 amarsakore and contributors.

Amplura is free software under the [GNU General Public License, version 3](LICENSE). You can use it, change it and share
it. If you give it to others, changed or not, they must also get the source code, under the same licence.

Versions up to 3.5.0, including Buds Control, were released under the MIT licence and stay available under it. The MIT
notice for that code, and for what contributors send in, is in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
