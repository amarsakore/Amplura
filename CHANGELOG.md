# Changelog

The full notes for each version are on the [releases page](https://github.com/amarsakore/Amplura/releases). Up to 2.0.1
the app was called Buds Control.

## 3.7.2 (2027-01-02)

**Fixed**
- Switching to an output Amplura does the volume for, such as USB speakers, played the sound at full volume for a moment
  before it was turned down. The same happened when switching away from it, when it was muted, and for about a second after
  the Mac woke up. Amplura now keeps these outputs turned down all the time, also while the Mac plays somewhere else.
- The first moment after a pause was louder than it should be, on these outputs and for apps with a lower volume of their own.
- While Amplura tries again to start an output that failed, the sound stays muted instead of playing at full volume.

**Changed**
- An app that plays on such an output by itself, while the Mac plays on another one, now plays at the volume you set for that
  output. Before, it played at full volume.

## 3.7.1 (2027-01-02)

**Fixed**
- *Allow* for the volume keys did nothing on macOS 27.3, and worked only the first time on older versions. It now opens the
  right page in System Settings every time.
- Under *Allow*, Amplura says what to do on that page. macOS has changed its name and the way an app is allowed there, so the
  steps are the ones for your version of macOS.
- On macOS 27.3 you can also allow Amplura for single apps only. That isn't enough for the volume keys, and Amplura now says
  so.

## 3.7.0 (2027-01-02)

**New**
- Some USB-C and other plugged-in devices say they have a volume, but changing it does nothing. For these you can switch on
  *Use Amplura's volume*: in the big panel, click the arrow next to the output. Amplura then changes the volume itself, and
  remembers the choice for each device.
- The volume keys on your keyboard can also work on outputs macOS has no volume for, such as many USB devices, TVs and
  monitors. Switch it on in *Settings › Volume and Calls*. It's off at first, because macOS asks you to allow it under
  Accessibility. On all other outputs the keys work as before.

**Fixed**
- With a mouse connected, opening or closing a row in the big panel no longer shows a scroll bar for a moment that pushes
  everything to the left and cuts off names.

## 3.6.1 (2026-12-27)

**Fixed**
- The icon set *Like macOS* now has the icons macOS itself shows for the noise modes of AirPods: a person with a faint ring for
  Off, with a dotted ring for Transparency, and with a solid ring for noise cancellation. In 3.6.0 they were different ones,
  and the person in *Off* was larger than in the other two.
- The charging case in *Like macOS* is filled, as in macOS.
- In *Like macOS*, AirPods have the icons of their own model, such as AirPods 4 or AirPods Pro 3. The newest ones need macOS 27.

## 3.6.0 (2026-12-27)

**New**
- *Settings › General* has three sets of icons for the earbuds, their case and the noise modes: Amplura's own, icons close to
  what macOS shows for AirPods, and simple shapes that suit any brand.

**Changed**
- *Sound Settings* is now called *macOS Sound Settings* in the menus and in *Settings › Outputs*, so it's clear that it opens the
  Mac's own settings.
- Amplura's license is now the GNU General Public License, version 3. Versions up to 3.5.0 stay under the MIT license.

## 3.5.0 (2026-12-25)

**New**
- You can disconnect a Bluetooth device from the Mac: earbuds, headphones or a speaker. In the small panel, point at the
  device and click the ✕. In the big panel, it's in the menu of the Mac's output, and you can also right-click the menu bar
  icon. The device stays paired, and Amplura doesn't connect it again by itself.

**Fixed**
- If two pairs of earbuds are connected and you disconnect the one in use, Amplura shows the controls of the other pair right
  away. Before, they only appeared once the other pair played.

## 3.4.0 (2026-12-23)

**New**
- An app that's set to an output that isn't connected still shows which one: its name is grey, and under the app it says
  "On the Mac's output", as that's where the app plays until the output is back. Before, it only said "Not connected".
- The small panel lists your output groups too, so you can switch to one with a click.
- A right click on the menu bar icon has Mute and all outputs and groups, next to your quick configs.
- A blue dot on the ••• button shows that a new version is available.
- Double-click an app's percentage to set it back to 100%, without Extra loud.
- When you scroll on the menu bar icon, a message shows the volume. You can switch these messages off in *Settings ›
  General*.

**Changed**
- Every choice in 3D Sound's options switches 3D Sound on. If the earbuds' own 3D audio is on, it's switched off, so only
  one of them works at a time.
- 3D Sound's slider is grey while 3D Sound is off.
- Settings asks before it deletes a quick config, and the name of a quick config looks like a text field.
- In *Settings › Outputs* you can remove an output that isn't connected from your own order.
- In *Settings › Gestures*, Left and Right look like the other choices in Settings.
- The daily check for a new version is on time even if the Mac was asleep, and it's tried again an hour later if it didn't
  work.
- VoiceOver says which mode, preset or tab is selected.

**Fixed**
- Escape in a text field of the panel leaves only that field. Before, it closed the whole panel, and what you had typed
  was lost.
- If you use the same keys for two things, Settings says what the keys are already used for. Before, it said that another
  app was using them.
- All shortcuts work again if you click on another window while Settings waits for new keys. Before, they stayed off until
  you went back.
- Recording an app ends when the app quits. Before, the recording went on without sound.
- "Reset every app and output" keeps the volume of a TV or monitor without its own volume. Before, it went to 100%.
- Scrolling down on the menu bar icon no longer unmutes the Mac.
- After "Release to phone", Amplura notices when the earbuds come back to the Mac by themselves within 5 seconds. Before, it
  still said they were with the phone.
- An equalizer preset saved under the name of a built-in one, such as "Rock", is called "Rock 2". Before, both had the
  same name, and the menu ticked both.
- A double click on a band of the earbuds' equalizer sets it to 0, as in the equalizer for apps.
- A long name or message beside the Record button no longer covers the buttons next to it.
- A device that doesn't say its sample rate shows "—" instead of "0 kHz".

## 3.3.2 (2026-12-23)

**Changed**
- "Check for Updates" in the panel's menu asks right away whether to install a new version, so you don't have to open the
  menu a second time. If there's no new version, or the check didn't work, a popup says so.
- If an update can't be downloaded or installed, a message says why. Before, only Settings showed it.
- macOS keeps Amplura's permissions after an update. It asks for Bluetooth and System Audio Recording one last time after
  the update to this version, because Amplura is now signed with a certificate that stays the same.

## 3.3.1 (2026-12-23)

**Fixed**
- An app that had Boost on in 3.2.3 or earlier now plays as loud as it did then, up to 4 times its normal level. 3.3.0
  made most of these apps louder. If you already use 3.3.0, set the volume of those apps again yourself, as Amplura no
  longer knows how loud they were.
- An app's Extra loud button is no longer lit while the app's effects are off for now. Clicking it switches Extra loud
  on, and the app's other effects with it. In 3.3.0 it lit up and nothing got louder.
- The bar at the bottom of the full panel moves along when you open or close an app's effects. In 3.3.0 it jumped.
- If you mute the Mac for a while, switch to another output and mute that one too, both are unmuted when the time is up.
  Before, the first one stayed muted.
- An output that's unplugged when its timed mute ends is unmuted when you plug it in again.
- "Muted until" is only shown for an output that is muted.
- Earbuds that offer more than three ways to connect, of which only the last one works, connect again. In 3.2.2 to 3.3.0
  they didn't.
- Output groups: muting mutes all outputs of the group. Before, only the first one went silent.
- Output groups: outputs without a volume of their own, such as many screens, follow the volume slider. Before, they
  played at full volume, or the other outputs were turned down twice.
- An app you send to such a screen plays at the volume you set for that screen, not at full volume.
- Output groups: if you take out the output that leads while the group plays, the next one leads. You can also take out
  outputs that aren't connected.
- An app that played on two outputs and now plays on one no longer keeps the delay of the slower one.
- If an output keeps failing, the app's own sound comes back. Before, the app stayed silent.
- Outputs that have a volume but can't be muted: Mute works.
- Fuller sound at low volume also works on outputs without a volume of their own.
- Recording works on outputs that run at 88.2 kHz or more. The file then has 44.1 or 48 kHz.
- Recording the whole Mac no longer records the sound twice while Amplura changes an app's sound.
- If recording stops because of an error, you see that message, also when part of it was saved.
- 3D Sound no longer goes silent for good after an app or a plug-in sends a broken value.
- Quick configs also bring back the settings of plug-ins that are already running.
- The shortcuts for the output's volume: while the output is muted, louder continues from the volume it had, and quieter
  leaves it muted. Before, it started again from 0%.
- "Quieter While Others Play" ignores apps that are muted or at 0%.
- Resetting the sound also ends the timed mutes of apps.
- Headphone profiles: more files can be read, such as files made on Windows and filters without a number.
- A saved equalizer with the wrong number of bands can't crash the app.
- Settings: "Use my own order" also adds outputs you connected while that page was closed, and the new name of a quick
  config is kept when you close the page while typing.
- The low battery notification comes for each pair of earbuds. Before, a warning for one pair could hold back the one
  for the next.
- The shortcut for noise control no longer shows a mode while the earbuds aren't connected.
- Samsung and Soundcore earbuds that say nothing after they connect again are asked for their state once more.
- Earbuds that connect over Bluetooth LE: when macOS restarts Bluetooth, Amplura notices that they're gone.
- Less memory is used after the popup closes and when you leave the list of headphones while it's still loading.

## 3.3.0 (2026-12-21)

**Changed**
- An app has one control to play louder than normal: Extra loud. The button in the app's row switches it on and off, and
  shows 2×, 3× or 4× when you point at it. Before, that button was a separate Boost, and both together could play an app
  up to 12 times as loud.
- Apps that had Boost on now have Extra loud on instead, also in quick configs. The Booster for the Mac's output is as it
  was.

## 3.2.3 (2026-12-21)

**Fixed**
- Quick configs: using one also sets the volume of an output group, shows the right volume for outputs that have none of
  their own, and brings back apps you had removed from the list.
- Quick configs: updating one no longer changes another with the same name, and a name can't be empty or used twice.
- `amplura://` links also find apps that aren't playing, output groups and hidden outputs.
- After you release your earbuds or switch to another pair, Amplura stops trying to play on the old ones.
- Switching on the earbuds' own 3D audio switches off Amplura's 3D Sound for them, also while the Mac plays on another
  output.
- The Stop button for Find earbuds is red.
- The same output can't be in a group twice.
- "Names and Shortcuts…" in the Quick Configs menu opens the right page of Settings.
- EarFun, SoundPeats, JBL, boAt, Nothing and Xiaomi earbuds: Find earbuds stops by itself after 30 seconds.
- Huawei, Sony and Sennheiser: damaged messages from the earbuds are ignored instead of being read as if they were right.
- Sennheiser: an old battery level is no longer shown after the earbuds disconnect.
- boAt: the equalizer stays visible when the earbuds refuse a change.
- AirPods: settings that a model doesn't have are no longer sent to it.

## 3.2.2 (2026-12-21)

**Fixed**
- Choosing a mode or a room for 3D Sound while its slider is at 0% sets the slider to 100%, so you can hear it.
- The shortcut that switches the output no longer shows the noise control popup.
- Round glass buttons are round again.
- OPPO, OnePlus and Realme earbuds: Find earbuds and the fit test end when the earbuds disconnect.
- OPPO, OnePlus and Realme earbuds: messages with a wrong length are ignored.
- Releasing your earbuds to your phone also ends an attempt to take them back, and unmutes the speakers.
- Earbuds that connect over Bluetooth LE get a second try before Amplura falls back to showing only their battery.
- Updating: Amplura only downloads from GitHub, checks that the download is complete and unchanged before it installs it,
  and shows an error if it can't start the new version.
- Other sounds starting or stopping no longer delay turning apps down for a call.
- A plug-in's window opens only once when you double-click.
- Recording: if the disk is full, recording stops with a message. A recording that couldn't start leaves no empty file.
- With one display above another, a click near the menu bar icon is recognized correctly.
- Choosing a headphone profile that can't be read shows a message.

## 3.2.1 (2026-12-21)

**Fixed**
- Choosing an output group no longer sets its outputs to the volume of the output you used before.
- When a timed mute of the Mac ends, the output that was muted is unmuted, also if you switched outputs meanwhile.
- Changing an app's volume with a shortcut or a link ends its timed mute. Before, the app stayed silent.
- If an output keeps failing, Amplura says so instead of stopping without a message.
- A plug-in that sends a broken value no longer leaves the sound stuck at full level.
- Broken numbers in a headphone profile are ignored instead of making the sound as loud as possible.
- If 3D Sound can't start, Amplura tries again.
- "Update to…" in the menu can't start a second download while one is running.
- The low-battery alert looks only at the earbuds in your ears. Before, one charging in the case could hold it back.
- One damaged setting no longer clears all the others in the mixer.
- OPPO, OnePlus and Realme earbuds: long names for a custom equalizer are sent correctly.
- Damaged equalizer presets and settings no longer crash the app.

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
