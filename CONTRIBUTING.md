# Contributing

Thank you for helping. What helps most right now: **try the app with your earbuds or headphones and tell us what
happened.** Nobody has reported yet how it works on real hardware of any brand except OnePlus, Realme and Samsung. That
includes AirPods.

## Report how your pair works

[Open a device report](https://github.com/amarsakore/Amplura/issues/new/choose). A log makes a fix much more likely.
Quit the menu bar app, then run:

```bash
/Applications/Amplura.app/Contents/MacOS/Amplura --cli status
```

It prints every message sent and received, then what the app understood. Look through it before posting: it can contain
the names and Bluetooth addresses of other devices your earbuds are paired with. Replace those with zeros.

## Build

You need macOS 14.2 or later and Apple's Command Line Tools (`xcode-select --install`). There's no Xcode project.

```bash
./build.sh                      # universal app in build/Amplura.app
open build/Amplura.app
```

To only check that the code compiles, which is much faster:

```bash
swiftc -typecheck -swift-version 5 -target arm64-apple-macos14.2 Sources/*.swift Sources/Brands/*.swift Sources/Sound/*.swift
```

The Liquid Glass look needs the macOS 26 SDK to build; `GlassCompat.swift` has the fallback for macOS 14 and 15.

## Add a brand or model

Read [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) first, then pick a driver like yours in `Sources/Brands/`:

| If the protocol… | Start from |
|---|---|
| uses Qualcomm's GAIA frames | `GaiaBrands.swift` (subclass `GaiaDriver`) |
| is a small set of commands on the serial port | `SerialBrands.swift` |
| runs over Bluetooth LE | `LowEnergyBrands.swift` |
| has frames, checksums and change reports | `NothingDriver.swift` or `HuaweiDriver.swift` |
| goes through macOS itself | `AppleDriver.swift` |

1. Subclass `BrandDriver`. Give it `services` (UUIDs only this brand has) and `names` (words in its Bluetooth names).
2. In `opened()`, ask for what the pair has. In `received(_:)`, split the bytes into frames and fill in `state`.
3. Override the setters it supports, such as `setNoise(_:level:)` or `setEQ(_:)`.
4. Add the class to `BudsDrivers.all` in `BudsDriver.swift`.
5. Describe the protocol in [docs/PROTOCOLS.md](docs/PROTOCOLS.md) and the models in
   [docs/SUPPORTED_DEVICES.md](docs/SUPPORTED_DEVICES.md).

A first version can be battery and noise control. The app shows a control only for what the driver reports, so there's
no interface to write.

**Rules that keep people's earbuds safe**

- Send only commands that are documented or that you recorded from the maker's own app. Never probe unknown ones on
  other people's hardware, and stay away from firmware, pairing and reset commands.
- Show a setting only after the pair has answered for it.
- Treat everything received as untrusted: check lengths before reading, and recover from garbage.
- Leave other makers' devices and speakers alone. Don't match on a service UUID that several brands share.

For a OnePlus, Oppo or Realme model, the catalog is generated: change `tools/generate_catalog.py`, or add the model to
`Sources/DeviceCatalogExtra.swift`.

## Licensing and credit

Amplura is under the [GPL, version 3](LICENSE). What you send in comes in under the MIT licence, whose text is in
[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md), and is released as part of Amplura under the GPL. You keep the
copyright to your work.

- **Only send what you may release under MIT:** your own work, or code under a licence that allows it, with its notice.
- **Facts are fine, code is not.** Many of the best protocol write-ups are in GPL or AGPL projects. Command numbers, frame
  layouts and field positions are facts. Don't copy or translate source code, comments or test recordings from there.
- **Always say where it came from:** at the top of the driver and in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

## Pull requests

**Before you start**

- For a fix or a new earbud model, just send it. For a new feature, or a change to how the app looks,
  [open an issue](https://github.com/amarsakore/Amplura/issues/new/choose) first, so you don't do work that can't be
  merged.
- One topic per pull request. Two fixes that don't need each other are two pull requests.

**What the change has to keep**

- It compiles without new warnings. GitHub checks that it compiles on every pull request that changes the code.
- It works on macOS 14.2, on Apple silicon and Intel. Newer system features need a fallback.
- No dependencies, no analytics, and no new connections to the internet.
- The app stays light. If your change runs all the time or on the audio thread, say what it does to memory and processor
  use.
- It matches the code around it: short comments that explain why, and plain words in the interface.
- The version number and `CHANGELOG.md` stay as they are. They change with the release.

**What to write**

- What changed and why, in a few sentences.
- What you tested on: the model, its firmware and your macOS version. "Not tested on hardware" is fine, as long as it's
  written down.
- A picture from before and after, if something looks different.
- No names or Bluetooth addresses of your devices, in the text, the logs or the pictures.

**What happens then**

I make Amplura in my free time, so a reply can take a few days. Leave "Allow edits by maintainers" on, so I can make small
changes myself instead of sending it back. Once it's merged, you're credited in the README.
