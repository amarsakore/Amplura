# Protocols

How Amplura talks to each brand: how a pair is recognised, what a frame looks like, and the commands the app uses.
All numbers are hexadecimal unless noted. `LE` is little endian, `BE` big endian.

These are facts about the devices, worked out and documented by the projects named in each section. If you build on them,
credit those projects. Only OnePlus, Realme and Samsung have been checked on real hardware here.

| Brand | Transport | Frame starts | Checksum | Driver |
|---|---|---|---|---|
| [OnePlus, Oppo, Realme](#oneplus-oppo-and-realme) | RFCOMM | `AA` | none | `OppoDriver` |
| [Samsung](#samsung) | RFCOMM | `FD` (`FE` on the first Buds) | CRC-16/XMODEM | `SamsungDriver` |
| [Sony](#sony) | RFCOMM | `3E` | 8-bit sum | `SonyDriver` |
| [Soundcore](#soundcore) | RFCOMM | `08 EE` / `09 FF` | 8-bit sum | `SoundcoreDriver` |
| [Huawei, Honor](#huawei-and-honor) | RFCOMM | `5A` | CRC-16/XMODEM | `HuaweiDriver` |
| [Nothing, CMF](#nothing-and-cmf) | RFCOMM | `55` | CRC-16/MODBUS | `NothingDriver` |
| [Xiaomi, Redmi](#xiaomi-and-redmi) | RFCOMM | `FE DC BA` | none, ends `EF` | `XiaomiDriver` |
| [Bose](#bose) | RFCOMM | none | none | `BoseDriver` |
| [Sennheiser](#sennheiser) | RFCOMM | `FF` (GAIA v3) | optional XOR | `SennheiserDriver` |
| [Sennheiser Momentum 3](#sennheiser-momentum-3) | RFCOMM | `EB FE` | CRC-8 | `Momentum3Driver` |
| [EarFun, SoundPeats, Moondrop](#earfun-soundpeats-and-moondrop) | RFCOMM | `FF` (GAIA) | optional XOR | `GaiaBrands.swift` |
| [Jabra](#jabra) | RFCOMM | `04 09` / `09 04` | none | `JabraDriver` |
| [JBL](#jbl) | Bluetooth LE | `AA` | none | `JBLDriver` |
| [Boat](#boat) | Bluetooth LE | counter | none | `BoatDriver` |
| [1More, Ugreen, Baseus](#1more-ugreen-and-baseus) | RFCOMM | varies | varies | `SerialBrands.swift` |
| [Any brand: Fast Pair](#google-fast-pair) | RFCOMM | none | none | `BasicDriver` |

## OnePlus, Oppo and Realme

Facts from oppo-pods, RawS-Music, Gadgetbridge and QuickBuds; commands confirmed on the OnePlus Buds 4 by buds4 and OpenBuds.

The buds have a HeyMelody control service ("enco link") on RFCOMM, channel 15 on the Buds 4.

```
AA <len> 00 00 <command, 16-bit LE> <seq> <payload length, 16-bit LE> <payload…>
```

`<len>` counts the bytes after it and is a LEB128 varint: one byte for most frames, more for long ones such as the list of
paired devices. Replies use the request's command with the high bit set (`0106` → `8106`).

| Command | Purpose |
|---|---|
| `0100` | hello; the reply is the buds' command list, a bitmap (bit 3 gestures, 8 noise control, 57 prompt volume…, decimal) |
| `0103` | product ID (Buds 4 = `065414`) |
| `0105` | firmware: `deviceType,versionType,version` triples (Buds 4: `126.126.105`) |
| `0106` | battery: `(id, level \| 80 if charging)` pairs; 1 left, 2 right, 3 case |
| `0109` | wear status: `(id, state)` pairs; 1 left, 2 right, 3 case. Bit 0: out of the case, bit 1: worn. Buds 4 also set bit 2 until they switch off: 7 worn, 5 not worn, 4 in the open case, 0 once its lid is closed |
| `010C [01 01]` | noise mode → bitmask |
| `0404 [01 01 <mask>]` | set noise mode |
| `010C [02 01]` / `0404 [02 01 <mask>]` | read / set the modes touch & hold switches between, with the same mask bits; one set for both buds, pushed as `03 02 01 <mask>`. An accepted set can still lose a bit, so it's read back |
| `0112` / `040B [01 address 00]` | paired devices (multipoint) / disconnect one of them. The address has the byte order of the list. A last byte of `02` unpairs the device, so the app never sends it |
| `0200` | which push types the buds offer (`04` = fit check result) |
| `0205 [count, ids…]` | subscribe to pushes (battery, wear, noise mode and paired devices), kept to the ones `0200` offers |
| `0204` | push from the buds; the first byte is the subscription type |
| `0108` / `0401 [count (side context gesture action)…]` | read / set touch gestures, several in one message; context `01` music, `06` during a call |
| `010D [n ids…]` / `0403 [id on]` | read / set features that are on or off: `04` auto play and pause, `06` low latency, `09` clear voices, `0B` Golden Sound, `11` dual connection, `1B` 3D audio, `1C` smart volume, `1D` bass boost |
| `0503 [n (id value)…]` | push when a feature switch changes |
| `0124` / `041B [FB 05 level]` | read / set the bass boost level (−5…+5) |
| `0130` / `0427 [level]` | read / set the prompt volume (1…10) |
| `0405 [01 \| 00]` | start / stop the fit check; result pushed as `04 (side result)…`: 1 good, 0 average, 6 poor |
| `0115` | the Golden Sound hearing profile stored on the buds (12 values, id and name) |
| `010F` / `0406 [id]` | read / set the EQ preset |
| `0504 [id]` | push when the EQ preset changes |
| `0122 [01 05]` / `0418 [02 …]` | list / rewrite custom EQs (bands as Hz and gain) |
| `0400 [01 \| 00]` | start / stop the find-my-earbuds sound |
| `0500`, `050C`, `051C`, `051D` | requests from the buds (the time, and three about the phone app), answered as HeyMelody does; some models drop the link otherwise |

On the Buds 4, mask bit 0 is off, 1 is ANC, 2 is transparency, 4 is max, 5 is moderate, 6 is mild, 7 is smart and 11 is
adaptive. The buds report some modes with a different bit than the one that sets them (transparency comes back as bit 8,
off as bit 3). The layout differs between models; the catalog (`DeviceCatalog.swift`) has each one's.

## Samsung

Facts from GalaxyBudsClient. Service `2e73a4ad-332d-41fc-90e2-16bef06523f2`. Another service UUID ends in the model number.

```
FD <length and flags, 16-bit LE> <message> <payload…> <CRC, 16-bit LE> DD
FE 00 <length> <message> <payload…> <CRC, 16-bit LE> EE         first Galaxy Buds (2019)
```

The length is the low 10 bits and counts message, payload and CRC. Flag `2000` marks a fragment. The buds send their whole
state when the channel opens.

| Message | Purpose |
|---|---|
| `61` / `60` | extended status / status; the layout depends on the model and revision |
| `26` | ask for everything |
| `88` | the app introducing itself |
| `78` / `77` | set noise control / it changed: 0 off, 1 ANC, 2 ambient, 3 adaptive |
| `83` | ANC level |
| `80`, `81` / `98`, `9B` | ambient sound (Buds, Buds+) / noise cancelling (Buds Live) |
| `86` | equalizer preset |
| `6C` | pause when a bud is taken out |
| `9D` / `9E` | fit check / its result |
| `A0` / `A1` | find, start / stop |

## Sony

Facts from both SonyHeadphonesClient projects and Gadgetbridge. Services `96cc203e-5068-46ad-b32d-e316f5e069ba` (first
version) and `956c7b26-d49a-4ba8-b03f-b17d393cb6e2` (second version, from about 2020).

```
3E <type> <sequence> <length, 32-bit BE> <payload…> <sum> 3C
```

`3C`, `3D` and `3E` inside are sent as `3D` and the byte with bit `10` cleared. Type `0C` is a command and `01` acknowledges
one; the acknowledgement carries the sequence number for the next command.

| Payload | Purpose |
|---|---|
| `00 00` → `01` | hello; a longer answer means the second version |
| `04 01`, `04 02` → `05` | model, firmware |
| `06 00` → `07` | list of functions, which decides everything asked after it |
| `22` (v2), `10` (v1) | battery: one level, left and right, or the case |
| `66`, `68` → `67`, `69` | read, set noise control and ambient sound |
| `50`, `56`, `58` → `51`, `57`, `59` | presets the model has, current equalizer, set it |
| `F6`, `F8` → `F7`, `F9` | system settings: auto pause, smart volume |

## Soundcore

Facts from OpenSCQ30. The service UUID starts with `0cf12d31-fac3-4553-bd80-d6832e7`; the last five digits differ per model.

```
08 EE 00 00 00 <command, 2 bytes> <total length, 16-bit LE> <body…> <sum>      to the buds
09 FF 00 00 01 <command, 2 bytes> <total length, 16-bit LE> <body…> <sum>      from the buds
```

`01 01` returns the whole state at once, laid out differently on every model. The model is the first four characters of the
serial number, so the driver keeps a list of fields for each. Battery levels come as fifths, tenths or percent, also
depending on the model. Others: `01 03` battery, `01 04` charging, `01 05` serial, `06 01` modes changed, `06 81` set modes,
`02 81` set equalizer.

## Huawei and Honor

Facts from OpenFreebuds. Serial port, on channel 1 or 16 (decimal) depending on the model.

```
5A <length, 16-bit BE> 00 <command, 2 bytes> (<type> <length> <value…>)… <CRC, 16-bit BE>
```

A read sends the types it wants with no value.

| Command | Purpose |
|---|---|
| `0107` / `0108`, `0127` | device information / battery, battery changed |
| `2B2A`, `2B04` | read, set noise control; `2B03` reports changes |
| `2B11`, `2B10` | read, set auto pause |
| `2B6C` | low latency |
| `2B4A`, `2B49` | read, set the sound preset |

## Nothing and CMF

Facts from omarchy-nothing-ear and ear-web. Service `aeac4a03-dff5-498f-843a-34487cf133eb`; channel 15, 16 or 28 (decimal).

```
55 <control, 2 bytes> <command, 16-bit LE> <length, 16-bit LE> <counter> <payload…> <CRC, 16-bit LE>
```

`C0xx` reads, `F0xx` writes, `40xx` and `70xx` answer them, and `E0xx` reports a change.

| Read | Write | Purpose |
|---|---|---|
| `C007` (`E001`) | | battery (changed) |
| `C01E` (`E003`) | `F00F` | noise control (changed) |
| `C042` | | firmware |
| `C00E` | `F004` | in-ear detection |
| `C041` | `F040` | low latency |
| `C01F`, `C050` | `F010`, `F01D` | equalizer preset, listening mode |
| `C044` | `F041` | 3-band custom equalizer |
| `C04E` / `C04F` | `F051` / `F052` | bass enhancement / spatial audio |
| `C018` | `F003` | gestures |
| | `F002` | find |

## Xiaomi and Redmi

Facts from redmi-buds-linux and Gadgetbridge. Service `0000fd2d-0000-1000-8000-00805f9b34fb`.

```
FE DC BA <flags> <opcode> <length, 16-bit BE> <counter> <data…> EF
```

An answer has a status byte before the counter. Before anything else, both sides prove they know Xiaomi's login function:
each sends 16 random bytes (`50`) and the other returns them transformed, then `51` confirms it. `02` reads battery and
firmware, `09` the current mode, `0E` reports changes, and `F3`, `F2`, `F4` read, set and report configuration:

| Configuration | Purpose |
|---|---|
| `02` | gestures |
| `07` | equalizer preset |
| `09` | find |
| `0B` | noise control and its level |
| `2F` | low latency |

## Bose

Facts from bosectl and Gadgetbridge. Serial port, or channel 8 or 2.

```
<block> <function> <operator> <length> <data…>
```

Operators: 1 get, 2 set, 3 status, 4 error, 5 start, 6 result. There is no start marker, so a stream that gets out of step
is dropped.

| Block, function (decimal) | Purpose |
|---|---|
| 0, 1 / 0, 5 | hello / firmware |
| 2, 2 | battery |
| 1, 5 / 1, 6 / 31, 3 | noise cancelling in eleven steps / by name, such as high (QC35) / as listening modes (newer models) |
| 1, 7 | 3-band equalizer |
| 1, 24 | auto pause |
| 9, 2 | notifications; the 700 reports changes only after this |

## Sennheiser

Momentum 4, Momentum True Wireless 4, Accentum and HDB 630. Facts from Gadgetbridge, momentumctl and
sennheiser-desktop-client. Service `a2129ff3-081b-4c45-8afe-469d9c4842ec`. Don't guess a channel: opening the wrong one can
switch these headphones off.

The framing is Qualcomm's GAIA, version 3, with vendor `0495`:

```
FF <version> <flags> <payload length> <vendor, 16-bit BE> <command, 16-bit BE> <payload…> [<XOR>]
```

Flag 1 adds the XOR byte and flag 2 makes the length two bytes. In the command, `0080` marks a report, `0100` an answer and
`0180` a failure.

| Read | Write | Purpose |
|---|---|---|
| `0603`, `0602` | | battery, charging |
| `1A05` | `1A04` | noise cancelling |
| `1805` | `1804` | transparency |
| `080D` | `080C` | auto pause |
| `1009` | `1008` | bass boost |
| `1002` | `1001` | one of five equalizer bands |
| `1201` | | firmware |
| | `0007` | ask for reports about a feature |

### Sennheiser Momentum 3

Facts from Gadgetbridge. Service `1ddce62a-ecb1-4455-8153-0743c87aec9f`. Only noise control can be changed, by switching
between noise cancelling and transparency.

```
EB FE 01 00 01 00 00 00 <length, 16-bit LE> <checksum> 00 <group, 16-bit LE> <command, 16-bit LE> <data…> 2A
```

The length and the checksum (CRC-8 with polynomial 07, starting from FF) cover the group, command and data. `2A` and `3F` inside are sent as `3F 2F` and `3F 3F`.

## EarFun, SoundPeats and Moondrop

Facts from Gadgetbridge. GAIA frames on the serial port, each brand with its own commands.

| | EarFun | SoundPeats | Moondrop Space Travel |
|---|---|---|---|
| Vendor | `000A` | `000A` | `001D` |
| Battery left, right, case | `0306`, `0307`, `0317` | `0306`, `0307`, `0323` | from macOS |
| Firmware | `0309` | `0309` | |
| Noise control, read / set | `0315` / `0314` | `0310` / `0311` | feature 8, command 3 / 4 |
| Noise cancelling level | `033B` / `033A` | | |
| Low latency | `0313` / `0312` | `030E` / `030F` | |
| Equalizer preset | | | feature 5, command 2 / 3 |
| Auto pause | `034A` / `0349` | | |
| Find | `0332` | `033A`, `033B` | |

## Jabra

Evolve 65, Evolve2 55 and Evolve2 65. Facts from Gadgetbridge. Serial port.

```
04 09 <counter> <kind> <feature, 16-bit BE> <data…>       request
09 04 <counter> <kind> <feature, 16-bit BE> <data…>       answer
```

The kind is `46` (get), `86` (set) or `C6` (answer) plus the length of the data. Features: `1202` battery, `13BE` noise
cancelling, `137E` equalizer on, `137D` its five bands, `0203` firmware, `0D4C` reports, and `FC00` every 15 s to keep the link
open.

## JBL

Tune Buds 2 and Tune Flex 2. Facts from Gadgetbridge. GATT service `65786365-6c70-6f69-6e74-2e636f6d0000`, write `…0002`,
notify `…0001`.

```
AA <command> <length> <data…>
```

Commands: `06` device information including battery (its length has two bytes), `25` battery, `91` noise control, `80` low
latency, `36` find.

## Boat

Models on Bluetrum chips. Facts from Boat-hearables-desktop. GATT service `fdb3`, write `ff17`, notify `ff18`.

```
<counter> <command> <kind> <part> <length> <data…>
```

The kind is 1 for a request, 2 for an answer and 3 for a report. The part holds the index and the number of parts of a long
message. Commands: `27` information (battery `01`, low latency `08`, spatial audio `18`), `28` reports, `20` equalizer, `25`
low latency, `32` spatial audio, `2A` find.

Boat also sells models on other makers' chips, whose protocols aren't known. They get the basics.

## 1More, Ugreen and Baseus

Facts from Gadgetbridge. Serial port, one small protocol per model.

| | Frame | Commands |
|---|---|---|
| 1More SonoFlow | `11 01 00 <command> …` | `4E` battery and firmware, `5F` / `5E` noise control |
| Ugreen HiTune Max5c | `AA BB CC <command> <length> <data> <CRC-16/ARC>`; answers start `DD EE FF`, reports `85 86 87` | `04` state, `05` EQ, `08` low latency, `09` noise control, `12` spatial audio |
| Baseus Bowie MC1 | `BA <command> <data>`; answers start `AA` and have a fixed length per command | `01` everything, `02` battery, `27` case, `23` / `24` low latency, `53` / `54` bass |

## Google Fast Pair

For earbuds without a driver. From Google's
[message stream specification](https://developers.google.com/nearby/fast-pair/specifications/extensions/messagestream).
Service `df21fe2c-2515-4fdb-8886-f12c4d67927c`.

```
<group> <code> <length, 16-bit BE> <data…>
```

Group `03`, code `03` is the battery: one byte, or three for left, right and case. The top bit means charging, and `7F` means
unknown. The app only listens on this channel and sends nothing.
