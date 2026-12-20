# Amplura

Amplura is Buds Control plus the Mac's sound: volume, outputs, a booster, and a mixer with each app's volume, effects and output. It's built from the same sources with `./build-amplura.sh`; `./build.sh` still builds Buds Control as it is.

## How it's put together

- The sound part is in `Sources/Sound`, which `build.sh` leaves out.
- `#if AMPLURA` marks the few places in the shared files where the two apps differ: the app that starts, the updater, how "is this Mac playing?" is answered, and which pair the controls are for.
- The bundle ID is `app.amplura.mac`, the one Amplura 1.x had, so it takes over its settings and login item. The first launch copies Buds Control's settings and never writes to them.
- The updater is off, since the releases it looks at are Buds Control's.
- The menu bar icon and the panel are Amplura's own (`GlassPanel.swift`), not a `MenuBarExtra`, which puts the content on a flat grey box. It starts below the menu bar and never behind the notch. Settings is still a SwiftUI window, opened with the action `SettingsCommand` picks up from the app's menu.
- The panel's window is clear, reaches the bottom of the screen and never resizes while it's open; resizing it frame by frame made the panel jitter. Only the glass in it moves, on SwiftUI's own animation. Clicks on the clear part go to whatever is behind and close the panel.
- The glass is one sheet with two sizes (`PanelState.big`). It's small when the app starts, and after that however it was left. Small it has the things used most; the ↔ button makes it grow to the left and shows everything. `SheetLayout` works out the size anew for every frame, and both contents hang from the right edge at the size they'll end up with, so nothing in them moves or is laid out again. The big content is made when the pointer comes near the button. Nothing on the sheet is glass itself (`PanelStyle`, `controlSurface` in `GlassCompat.swift`): glass can't see through glass, so stacking it only turns it grey. `GlassSheet` puts a thin coat under the text, because dark glass over a white page (or light glass over a black one) turns a middle grey that small text is lost on. Buds Control keeps its cards and glass buttons.
- Every row sits on one grid (`PanelStyle`): icons centred in a 30 pt column 14 pt from the edge, text and sliders starting at 54 pt, buttons ending 14 pt from the other edge, all round buttons 24 pt, and 12 pt above and below what's between two hairlines. With one output the header already names it, so the list is left out. In the big panel (`Grid`) rows are 32 pt high and 4 pt apart, and every button, menu, pill and field is 24 pt high on `controlSurface`.
- The earbuds' part is laid out by `BudsGrid` from what the pair can do: two columns of the same length on the same lines. With an odd number, a way to the settings takes the last place, so no mix of features leaves a hole.
- With several pairs connected, the controls are for the one the Mac plays to, and follow it (`outputChanged`). `PairSwitch` shows the pairs side by side with their battery levels and which one plays. A pair picked there stays (`picked`) until the sound goes somewhere else, and picking one doesn't move the sound. The app talks to one pair at a time; the other's level is the one macOS has, or else the last one the app read. `SteadyHeight` keeps the panel from folding up while the other pair answers. Buds Control keeps showing a pair with controls of its own instead.
- Settings has two tabs, `AmpluraSettings.swift`: the app and its sound, and everything about the earbuds. Every row is a title, a line that explains it where needed, and one control at the end. `SetupSections`, `GestureSettings` and `DeveloperSettings` are shared with Buds Control.
- Text in the panel has two styles: headings (11 pt semibold) and everything else (10 pt medium). What's selected shows in its colour and pill, never in bolder text.
- A slider moves many times a second, so levels are objects of their own (`SoundLevel`, `SourceState`) and only the row that shows one follows it (`Following`). A menu is redrawn only when what it lists changes (`MenuContents`). Putting a level back into a `@Published` of `SoundController` or `Mixer` makes every step redraw the whole panel, ten times the work.

## The mixer

| File | What it does |
|---|---|
| `Mixer.swift` | The settings for each app and output, groups, quick configs, shortcuts, timed mutes, turning others down during calls, and the list of apps. Turns them and what's playing into a plan for the engine. |
| `MixEngine.swift` | Makes what's heard match the plan: what is taken over, when, and where it plays. Starts over when Core Audio stalls. |
| `MixParts.swift` | `TapInput` listens to apps with a Core Audio process tap; `OutputBus` mixes and plays on one output. |
| `MixDSP.swift` | Filters, gain, even volume, crossfeed, a look-ahead limiter at −1 dBFS, the lock-free ring between the two and the resampler that keeps two clocks together. |
| `MixSettings.swift` | What can be set for a source, the equalizer presets, and what it comes down to. |
| `EffectUnits.swift`, `HeadphoneEQ.swift` | Audio Units (in their own process), and AutoEq's headphone profiles. |
| `SoundApps.swift` | Which apps play, and where. Helpers count as the app they belong to. |
| `SoundController.swift`, `SystemSounds.swift` | The Mac's output, microphone and alerts. |
| `Recorder.swift` | Records the Mac or one app to `~/Music/Amplura`. |
| `MixerViews.swift`, `EffectViews.swift`, `BudsSection.swift` | The big panel, the effects of a row, and the earbuds' part. |
| `AmpluraSettings.swift`, `SoundLink.swift` | The settings window, and links. |

Things that aren't obvious:

- Sound that nothing is done to is left alone: it isn't tapped, has no delay and costs nothing. While nothing plays, nothing runs.
- A tap mutes the original only while it's being read and belongs to the app's process, so if Amplura quits or crashes, macOS plays the normal sound by itself.
- The tap sits in an aggregate device of its own. With the output in there too, Core Audio lines it up with that output, which on Bluetooth adds ~185 ms.
- On several outputs at once, each tells how long a sound takes from the ring to the ear (`lag`), its own queue included, and the quicker ones wait for the slowest.
- Amplura plays to the output itself. `BudsAudio.isRunning` therefore asks whether *other* apps are playing (`Playback.routed`), or the buds would never be handed to the phone when the Mac goes silent.
- Siri's listener (`com.apple.CoreSpeech`) counts as playing on the speakers whenever anything else does, so it's ignored.
- The booster's 125, 150, 175 and 200% play at 1.5, 2, 2.5 and 3 times the level. Below 100% an app's slider follows the ear (its square).
- Outputs without a volume of their own get one from Amplura.
- Even volume measures loudness without the lowest bass, aims for −18 dB, comes down in about a tenth of a second and up over two. Below −50 dB it holds still, so silence isn't turned up to hiss.
- Crossfeed gives each ear some of the other side's lower sounds, 0.3 ms late. It only touches what differs between the sides, so voices in the middle stay as they are.
- An app that plays and uses the microphone counts as in a call. Others go down a second after it begins and come back two seconds after it ends. Their own volume isn't changed.
- An app taken out of the list leaves when it stops playing, whatever is set for it, and is back the next time it plays.
- A quick config can start by itself, when an output connects or an app opens. Each output or app starts one config.
- Headphone profiles are fetched from AutoEq on GitHub, and only when someone searches for one.

## Links

`open "amplura://config/Evening"` does what the panel does, for Shortcuts and scripts: `config/Name`, `output/Name`, `volume/50`, `volume/Spotify/50`, `mute`, `mute/Spotify`, `panel`.

## What it can't do without a driver

An app's sound can only be handed to another app as a microphone through a loopback driver. If one is installed, such as BlackHole, it shows under "To Other Apps" in an app's output menu. Effects on the microphone and groups that show up in System Settings would need one too.
