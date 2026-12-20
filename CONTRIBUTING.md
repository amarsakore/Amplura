# Contributing

Thank you for helping. The most useful thing right now is simple: **try the app with your earbuds or headphones and say
what happened.** Every brand except OnePlus, Realme and Samsung is waiting for its first report from real hardware, AirPods
included.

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

A first version can be battery and noise control. The app shows a control only for what the driver reports, so there's no
interface to write.

**Rules that keep people's earbuds safe**

- Send only commands that are documented or that you recorded from the maker's own app. Never probe unknown ones on
  other people's hardware, and stay away from firmware, pairing and reset commands.
- Show a setting only after the pair has answered for it.
- Treat everything received as untrusted: check lengths before reading, and recover from garbage.
- Leave other makers' devices and speakers alone. Don't match on a service UUID that several brands share.

For a OnePlus, Oppo or Realme model, the catalog is generated: change `tools/generate_catalog.py`, or add the model to
`Sources/DeviceCatalogExtra.swift`.

## Licensing and credit

Amplura is MIT. Many of the best protocol write-ups are in GPL or AGPL projects, so:

- **Facts are fine, code is not.** Command numbers, frame layouts and field positions are facts. Don't copy or translate
  source code, comments or test recordings from a project whose licence doesn't allow it here.
- **Always say where it came from:** at the top of the driver and in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

## Pull requests

- One topic per pull request, with a short description of what changed and why.
- Say what you tested on: the model, its firmware and your macOS version. "Not tested on hardware" is fine, as long as it's
  written down.
- Match the code around yours: short comments that explain why, and plain words in the interface.

By contributing you agree that your work is released under the [MIT licence](LICENSE). You'll be credited in the README.
