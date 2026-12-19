# Amplura

Amplura is Buds Control plus the Mac's sound: volume, output switching and a booster. It's built from the same sources with `./build-amplura.sh`; `./build.sh` still builds Buds Control as it is.

## How it's put together

- The sound part is in `Sources/Sound`, which `build.sh` leaves out.
- `#if AMPLURA` marks the few places in the shared files where the two apps differ: the app that starts, the Sound and Updates sections in Settings, and how "is this Mac playing?" is answered.
- The bundle ID is `app.amplura.mac`, the one Amplura 1.x had, so it takes over its settings and login item. The first launch copies Buds Control's settings and never writes to them.
- The updater is off, since the releases it looks at are Buds Control's.
- The menu bar icon and the panel are Amplura's own (`GlassPanel.swift`), not a `MenuBarExtra`, which puts the content on a flat grey box. Settings is still a SwiftUI window, opened with the action `SettingsCommand` picks up from the app's menu.
- The panel's window is clear, reaches the bottom of the screen and never resizes while it's open; resizing it frame by frame made the panel jitter. Only the glass in it moves, on SwiftUI's own animation. Clicks on the clear part go to whatever is behind and close the panel.
- The glass is two sheets: sound and the buds' main controls, and the second one behind the chevron, which flows out of the first. Nothing on a sheet is glass itself (`PanelStyle`, `cardSurface` and `panelPillButton` in `GlassCompat.swift`): glass can't see through glass, so stacking it only turns it grey. Buds Control keeps its cards and glass buttons.
- Every row sits on one grid (`PanelStyle`): icons centred in a 30 pt column 14 pt from the edge, text and sliders starting at 54 pt, buttons ending 14 pt from the other edge, all round buttons 24 pt, and 12 pt above and below what's between two hairlines. With one output the header already names it, so the list is left out.
- Text in the panel has two styles: headings (11 pt semibold) and everything else (10 pt medium). What's selected shows in its colour and pill, never in bolder text.

## The booster

| File | What it does |
|---|---|
| `Booster.swift` | Decides when to boost: the booster is on and an app is playing to the output. Restarts after format changes (buds entering call mode), sleep, and stalls. |
| `BoostTap.swift` | One run: a Core Audio process tap in, the real output out. |
| `BoostDSP.swift` | Gain, a look-ahead limiter at −1 dBFS, and the lock-free queue between the two. |
| `SoundPermission.swift` | System Audio Recording, which the tap needs. |
| `SoundController.swift` | Outputs, volume, mute, and the booster's settings. |

Things that aren't obvious:

- The tap mutes the original only while it's being read and belongs to the app's process, so if Amplura quits or crashes, macOS plays the normal sound by itself.
- The booster streams to the output itself. `BudsAudio.isRunning` therefore asks whether *other* apps are playing, or the buds would never be handed to the phone when the Mac goes silent.
- Siri's listener (`com.apple.CoreSpeech`) counts as playing on the speakers whenever anything else does, so it's ignored.
- 125, 150, 175 and 200% play at 1.5, 2, 2.5 and 3 times the level.
