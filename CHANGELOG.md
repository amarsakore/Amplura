# Changelog

The full notes for each version are on the [releases page](https://github.com/amarsakore/Amplura/releases). Up to 2.0.1
the app was called Buds Control.

## 3.3.0 (2026-12-21)

**Changed**
- Merged per-app Boost and Extra loud into one control. Each app's row button now toggles Extra loud and shows its active multiplier (`2×`, `3×`, or `4×`) in the tooltip and accessibility label. Saved settings and quick configs with per-app Boost turned on migrate automatically to Extra loud (keeping the saved multiplier, default `2×`) without stacking both gains. The Mac output Booster is unchanged.

## 3.2.3 (2026-12-21)

**Fixed**
- Quick configs: updating a config now matches it by ID instead of name; applying a config refreshes soft-volume sliders, applies saved group volume, restores previously removed favorites, clears fade timers, and updates call ducking; delayed triggers re-check that the trigger still matches; renaming trims whitespace, rejects blank or duplicate names, and allows clearing the field while typing.
- Audio routing and links: `makeDefaultOutput` retries stop when a pair is released or switched; `allDevices` slices to the returned device count; `amplura://` links also find running or saved apps, output groups, and hidden devices.
- 3D Sound: switching on the earbuds' own 3D switches off Amplura's 3D on the earbuds even when another output is default.
- UI and system: the Find earbuds Stop button is now red; `FittingScroll` keeps child views and focus intact when switching between scrolling and non-scrolling; `MenuContents` refreshes when hidden virtual devices change; `GroupEditor` prevents duplicate members; `ConfigMenu` opens Settings to Quick Configs; `DeviceRates` checks the watched device weakly; `MeterView` unregisters when its source clears; `HotKeyCenter` checks return codes and signature; only one `ShortcutRecorder` listens at a time; AutoEq uses standard cache headers, caps downloads at 5 MB, and rejects encoded path traversal, `?`, and `#`; `InputController` clears a disconnected or overridden picked microphone; alert volume clamps to 0–100%; `SampleRate.choices` slices to the returned size; raw hex sends reject odd lengths; RFCOMM writes guard the `UInt16` length limit; `MixEngine` fails cleanly if an output UID is empty; `--cli` waits only for state the action needs; `UnitHost` copies substituted left and right buffers independently; `Spatializer` guards buffer count and frame size in its source block.
- Brand drivers: added a 30 s auto-stop timer for Find earbuds across EarFun, SoundPeats, JBL, boAt, Nothing, and Xiaomi (cleared on disconnect); tightened Huawei TLV bounds so values never read into the CRC; checked Sony declared payload length and reset `overflowed`/`noise` on close; cleared Sennheiser battery levels on close and added an overflow flag to Momentum 3; kept boAt EQ visible on a rejected change; kept Soundcore's unread state until a known model is found; gated AirPods delayed reads on a generation counter and rejected unsupported Adaptive or gesture values.

## 3.2.2 (2026-12-21)

**Fixed**
- Picking a 3D Sound mode or room while the 3D slider is at 0% now restores the amount to 100% so 3D Sound actually turns on.
- The switch-device shortcut no longer shows the noise-mode popup.
- Circular glass buttons stay round instead of turning into capsules.
- `TCCAccessPreflight` now uses the correct 32-bit return type (`CInt`).
- OPPO, OnePlus and Realme earbuds: disconnecting cancels fit-test and find-earbuds timers, clears their flags, and stops delayed requests from running on a later connection. Rejected find-earbuds commands cancel their timer, skipped sends no longer record old sequence numbers, and out-of-range noise bits are ignored.
- OPPO, OnePlus and Realme frame parser now rejects lengths shorter than a header or larger than the frame instead of skipping ahead or truncating.
- Reconnecting over Bluetooth: guards nil IOBluetooth callbacks, ignores reopened channels while released or sent away, cleans up take-back and muted speakers when releasing, keeps the 8 s connecting limit across candidate channels, validates BLE link identity and allows two BLE attempts before falling back, and clears BLE callbacks on close.
- Updater: requires HTTPS on GitHub hosts (including redirects), prevents concurrent downloads, swaps on the same volume, rejects symlinked `.app` entries, checks code signature validity before swapping, and reports an error instead of quitting if relaunch fails.
- Mixer and audio: fails with backoff if muting the original sound fails during `.joining`, uses cancellable fade timers, prevents unrelated activity from delaying call ducking, ignores late-loaded plug-ins that were removed, and prevents duplicate plug-in editor windows.
- Recording: ignores late callbacks from earlier recordings, removes empty files created before a setup failure, and stops with an error if writing fails.
- Other fixes: updates notification authorization on the main thread, removes a force-unwrap in hotkey naming, skips empty equalizer commits, adds an upper screen bound for menu bar icon clicks on stacked displays, matches URL schemes case-insensitively (including custom schemes) and rejects extra path segments on `mute`, and reports non-UTF-8 headphone profile files.

## 3.2.1 (2026-12-21)

**Fixed**
- Selecting an output group now uses the active member's own volume instead of the previous output's volume, and missing volume readings no longer push 100% to a group.
- A timed mute of the whole Mac now remembers which output was muted and unmutes only that output when the timer ends.
- Volume and mute shortcuts and `amplura://` links now end an app's timed mute instead of leaving the app silent. Unmuting the whole Mac through the slider or media keys ends its timer too.
- When an output stalls five times in a row, Amplura now reports a problem instead of stopping quietly.
- Invalid values (NaN or infinity) from a plug-in no longer stick in filters or pin output to full level, and invalid values in AutoEq files are ignored instead of turning into maximum boost.
- If the 3D Sound engine fails to start, Amplura now retries it instead of staying off until you pick another room or mode.
- The "Update to…" menu item is disabled while downloading or installing, so it cannot start a second download.
- Low-battery alerts now check only the earbuds in use, so a bud charging in the case does not hide a low bud in your ear.
- One invalid field in saved mixer settings no longer clears all other mixer settings.
- The Audio Unit input block no longer builds an array on the audio thread and clamps frame counts to its buffer size.
- OPPO, OnePlus and Realme: outbound messages longer than 120 bytes now encode their length in LEB128 so long custom equalizer names match the protocol.
- Added guards for reversed or empty equalizer gain ranges, zero-height sliders, equalizer presets without 10 bands, and out-of-range saved gesture sides.

## 3.2.0 (2026-12-21)

**Added**
- 3D Sound for headphones and earbuds: the sound seems to come from seven speakers around you instead of from inside
  your head. You can choose Natural or Light, no room, a room or a hall, and how much bass. It's for all the sound of an
  output, or for one app. By Artsem Kniazeu.
- Only one 3D is on at a time. Switching on Amplura's 3D switches off the earbuds' own 3D audio, and the other way
  round.

**Changed**
- Alerts and 3D Sound have an icon before their slider, like the other rows.

**Fixed** (most of these by Artsem Kniazeu)
- Moving one equalizer band through 0 dB no longer makes the other bands glide.
- With a 4× boost, peaks stay below −1 dBFS, and there is less distortion.
- Output groups stay lined up at 96 and 192 kHz.
- Catching up after a gap in the sound fades instead of clicking.
- Earbuds that close the connection right away were tried 477 times in 10 minutes. Now they're tried 8 times.
- OPPO, OnePlus and Realme earbuds: a damaged message no longer stops the reading of the next ones.
- The panel no longer covers the update question or a plug-in's window.
- Fewer wakeups and Core Audio calls, for example while you move a volume slider.

## 3.1.0 (2026-12-20)

**Added**
- Virtual devices, such as BlackHole, Zoom's or a Multi-Output Device, now appear in the lists of outputs and
  microphones. You can hide them in Settings › Outputs.
- Keyboard shortcuts to change or mute the volume of the current output. They also work for TVs and monitors, where the
  Mac's volume keys do nothing.
- When one bud is in the case, Amplura says "In case". The battery ring and the menu bar then show the bud you're using.
  Before, OnePlus Buds 4 in a closed case looked as if they were in use.

**Changed**
- Amplura uses much less memory: 13 MB after it starts, and half as much as before after heavy use. Closed windows are
  now cleared, and windows are created only when you open them.
- Amplura looks for a new version once a day. You can turn this off in Settings › General. It still asks before it
  installs anything.
- The big panel shows the battery in three boxes, like the small panel.
- To send an app's sound to a virtual device, choose it from the normal list of outputs. The separate "To Other Apps"
  menu is gone.

**Fixed**
- The small panel showed the name of your earbuds twice.
- "Connecting…" was shown twice while the earbuds came back from the phone.
- Outputs whose volume the Mac can't change now get a volume slider.

## 3.0.0 (2026-12-20)

Buds Control is now called **Amplura**. It has the same controls for your earbuds, and new features for all the sound on
your Mac.

**Added: the sound of your Mac**
- A mixer: each app has its own volume, mute button, output, effects and level meter.
- A booster for each output, and up to 4 times the normal level for a single app. A limiter keeps loud moments from
  distorting.
- Effects for one app or for everything on an output: an equalizer with 10 bands and 23 presets, headphone correction
  from AutoEq or a file, even volume, fuller sound at low volume, crossfeed, stereo width, balance and Audio Units.
- Output groups to play on several outputs at once, your own order of outputs, and a volume slider for outputs that have
  none.
- Quick configs that save your setup. Start them with a click or a shortcut, or automatically when an output connects or
  an app opens. Links (`amplura://`) do the same from Shortcuts and scripts.
- Recording, microphone level, alert sounds, sample rates, muting for a set time, and making other apps quieter during
  calls.
- No audio driver to install. The sound of apps you don't change isn't touched.

**Added: your earbuds**
- AirPods: noise control with Adaptive, what press and hold does, ear detection and battery. Not yet tested on a real
  pair.
- Two connected pairs show side by side. The controls are for the pair that's playing.

**Changed**
- A new panel in two sizes, new settings with a separate section for earbuds, and a new icon.
- The menu bar icon shows the earbuds and their battery while the sound plays on them. Otherwise it shows the symbol of
  the current output.
- **Switch to** lists only pairs that are connected.
- Brand names are written the same way everywhere.
- Amplura needs macOS 14.2 or later. Your settings from Buds Control are copied when you first open it.

**Fixed**
- Galaxy Buds: the app tells you when a noise mode needs both buds in your ears, and it keeps the strength of ANC you
  chose. Tested on Galaxy Buds Pro.

## 2.0.1 (2026-12-19)

**Added**, on OnePlus, Oppo and Realme buds that have them
- Choose which noise modes touch & hold switches between.
- Dual connection: a switch, and the devices the buds know.

## 2.0.0 (2026-12-19)

Buds Control is now universal: it works with earbuds and headphones of every brand.

**Added**
- Controls for 17 more brands: Samsung, Sony, Soundcore, Huawei/Honor, Nothing/CMF, Xiaomi/Redmi, Bose, Sennheiser,
  Boat, JBL, Jabra, EarFun, SoundPeats, Moondrop, 1More, Ugreen and Baseus. Not yet tested on real hardware.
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

- 3D audio, bass boost and its level, auto play and pause, smart volume, clear voices, prompt volume and firmware
  version.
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
