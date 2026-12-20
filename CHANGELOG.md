# Changelog

The full notes for each version are on the [releases page](https://github.com/amarsakore/Amplura/releases). Up to 2.0.1 the
app was called Buds Control.

## 3.1.0 (2026-12-20)

**Added**
- Virtual devices, such as BlackHole, Zoom's or a Multi-Output Device, are in the lists of outputs and microphones. A switch in
  Settings › Outputs hides them.
- Shortcuts for the output's volume. They also work on TVs and monitors, where the keyboard's volume keys do nothing.
- A bud that's in the case says "In case". The battery ring and the menu bar count the one you're using. The wear reports of
  OnePlus Buds 4 weren't understood before.

**Changed**
- Uses far less memory: 13 MB after it starts, and half as much as before after heavy use. What's on the panel and in
  Settings is let go after they close, and nothing is made in advance.
- Looks for a new version once a day, unless you turn that off in Settings. It still asks before it installs.
- The big panel shows the battery in the same three cells as the small one.
- Virtual devices are listed with the other outputs of an app, instead of under "To Other Apps".

**Fixed**
- The small panel names your earbuds once: no heading of their own when the list of outputs already has them.
- While they come back from your phone, "Connecting…" shows once.
- Outputs with a volume that can only be read get one from Amplura, as those without any do.

## 3.0.0 (2026-12-20)

Buds Control is now **Amplura**: the same controls for your earbuds, and a whole audio suite for the Mac around them.

**Added: the sound of your Mac**
- A mixer: each app has its own volume, mute, output, effects and level meter.
- A booster for each output, and up to 4 times the level for a single app, with a look-ahead limiter at −1 dBFS.
- Effects for an app, or for everything on an output: 10-band equalizer with 23 presets, headphone correction from AutoEq
  or a file, even volume, full sound at low volume, crossfeed, stereo width, balance and Audio Units.
- Output groups, an order for your outputs, and a volume for outputs that have none.
- Quick configs, by click, shortcut, output or app. Links for Shortcuts and scripts (`amplura://`).
- Recording, the microphone's level, alerts, sample rates, timed mutes, and other apps stepping back during calls.
- No audio driver to install. Sound you don't change isn't touched.

**Added: your earbuds**
- AirPods: noise control with Adaptive, what press and hold does, ear detection and battery. Not yet tested on a real pair.
- Two connected pairs side by side. The controls follow the one that plays.

**Changed**
- A new panel in two sizes, new settings with the earbuds in a section of their own, and a new icon.
- The menu bar icon shows the earbuds with their battery when they play, and the output's own symbol otherwise.
- **Switch to** lists only pairs that are connected.
- Brand names are written the same way everywhere.
- Needs macOS 14.2 or later. Settings from Buds Control are copied on the first launch.

**Fixed**
- Galaxy Buds: the app says when a noise mode needs both buds in, and keeps the strength of ANC. Tested on Galaxy Buds Pro.

## 2.0.1 (2026-12-19)

**Added**, on OnePlus, Oppo and Realme buds that have them
- Choose which noise modes touch & hold switches between.
- Dual connection: a switch, and the devices the buds know.

## 2.0.0 (2026-12-19)

Buds Control is now universal: it works with earbuds and headphones of every brand.

**Added**
- Controls for 17 more brands: Samsung, Sony, Soundcore, Huawei/Honor, Nothing/CMF, Xiaomi/Redmi, Bose, Sennheiser, Boat,
  JBL, Jabra, EarFun, SoundPeats, Moondrop, 1More, Ugreen and Baseus. Not yet tested on real hardware.
- Battery, sound output and switching to your phone for any other Bluetooth earbuds or headphones, with the case and
  charging on those that have Google Fast Pair.
- Over-ear headphones get their own icon, wording and one battery level.
- Custom equalizers with 3 to 10 bands.
- **Switch to** in the ••• menu, when more than one pair is paired.

**Changed**
- Each protocol is a driver of its own, so a brand can be added without touching the rest of the app.
- A pair whose own controls don't answer gets the basics within a few seconds.
- The fit check's buttons have the same pill shape as the others.

**Fixed**
- The equalizer's knob no longer covers the label at the lowest setting.

## 1.5.0 (2026-12-18)

- 3D audio, bass boost and its level, auto play and pause, smart volume, clear voices, prompt volume and firmware version.
- 23 more OnePlus, Oppo and Realme models, matched by Bluetooth name first.
- Sends only what the buds say they support, and answers the requests some models make when they connect.

## 1.4.1 (2026-12-18)

- Single tap, slide and call gestures. The case's last battery level after the lid closes.
- No longer asks the buds to connect on its own; it waits for macOS.
- Selectors take clicks anywhere on a segment, with fewer redraws.

## 1.4.0 (2026-12-18)

- Switch between this Mac and a phone, by hand or automatically.
- Battery percentage in the menu bar, a low-battery notification and an update checker.
- Your own equalizer presets, Stop gestures, Golden Sound and the ear tip fit check.
- Realme Buds Air 5 noise control. No more reconnect storms. The packet log stays in memory.

## 1.3.5 (2026-11-14)

- No more endless "Connecting…" when the buds left while the Mac was asleep.

## 1.3.4 (2026-11-09)

- Steadier equalizer switching, and live updates when the buds change it.

## 1.3.3 (2026-11-09)

- Optionally puts back the noise mode and low latency you last picked.

## 1.3.2 (2026-11-09)

- Reconnects after sleep, and reads long messages from the buds.

## 1.3.1 (2026-11-09)

- The status line under the name no longer gets cut off.

## 1.3.0 (2026-11-09)

- OnePlus, Nord, Oppo Enco and Realme earbuds: 105 models, each with only its own settings.

## 1.2.0 (2026-11-09)

- macOS 14 and 15 support. OnePlus Buds Pro 3 compatibility.

## 1.1.0 (2026-11-08)

- Equalizer, low latency, find my earbuds and gestures.

## 1.0.0 (2026-11-08)

- First release, for the OnePlus Buds 4: noise control, battery, shortcuts and automatic reconnect.
