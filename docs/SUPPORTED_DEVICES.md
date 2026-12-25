# Supported devices

What works with which earbuds and headphones, and how it was tested. If yours isn't listed, it still gets the
[basics](#everything-else). To report how a pair works, [open a device report](https://github.com/amarsakore/Amplura/issues/new/choose).

| Status | Meaning |
|---|---|
| ✅ Real hardware | Someone used the app with that model |
| 🔁 Shared protocol | The model is in the catalog and uses the same protocol as tested ones; no report yet |
| 🧪 Simulated | Tested against recorded messages or a simulated device; no report yet |
| 📄 Documented | Written from protocol documentation and checked with made-up messages; no report yet |

## OnePlus, Oppo and Realme

The catalog has 128 models and variants, by product ID and Bluetooth name. It says which noise modes, levels and presets a
model has. Everything else comes from what the buds themselves report.

### Tested on real hardware

| Model | By | What was tested |
|---|---|---|
| OnePlus Buds 4 | [@amarsakore](https://github.com/amarsakore), [@artsemkniazeu](https://github.com/artsemkniazeu) | Everything the app offers, across releases |
| OnePlus Buds Pro 3 | [@Vikas1712](https://github.com/Vikas1712) | Switching to a phone and back, sound output ([#17](https://github.com/amarsakore/Amplura/pull/17)) |
| Realme Buds T500 Pro, Buds T310 | [@lsrik19](https://github.com/lsrik19) | Equalizer switching ([#11](https://github.com/amarsakore/Amplura/pull/11)) |
| Realme Buds Air 5 | [@krnya](https://github.com/krnya) | Found a noise-control fault on a real pair; the fix was checked against its recorded answers, not yet live ([#15](https://github.com/amarsakore/Amplura/pull/15)) |

### 🔁 In the catalog

<details>
<summary><b>OnePlus</b> (30 names)</summary>

OnePlus Buds, OnePlus Buds 3, OnePlus Buds 3V, OnePlus Buds 4, OnePlus Buds Ace, OnePlus Buds Ace 2, OnePlus Buds Ace 3, OnePlus Buds Clip, OnePlus Buds N, OnePlus Buds Pro, OnePlus Buds Pro 2, OnePlus Buds Pro 2（轻享版）, OnePlus Buds Pro 2R, OnePlus Buds Pro 3, OnePlus Buds V, OnePlus Buds Z, OnePlus Buds Z2, OnePlus Bullets Wireless Z2, OnePlus Bullets Wireless Z3, OnePlus Bullets Wireless Z2 ANC, OnePlus Flow Buds, OnePlus Nord Buds 2, OnePlus Nord Buds 2r, OnePlus Nord Buds 3, OnePlus Nord Buds 3 Pro, OnePlus Nord Buds 3r, OnePlus Nord Buds 4, OnePlus Nord Buds 4 Pro, OnePlus Nord Buds CE, OnePlus Open Buds

</details>

<details>
<summary><b>Oppo</b> (57 names)</summary>

Oppo Enco Air, Oppo Enco Air 3i, Oppo Enco Air Lite, Oppo Enco Air2, Oppo Enco Air2 Pro, Oppo Enco Air2（新声版）, Oppo Enco Air2i, Oppo Enco Air3, Oppo Enco Air3 Pro, Oppo Enco Air3i, Oppo Enco Air3s, Oppo Enco Air4, Oppo Enco Air4 Pro, Oppo Enco Air4（新声版）, Oppo Enco Air4i, Oppo Enco Air4s, Oppo Enco Air5, Oppo Enco Air5 Pro, Oppo Enco Air5s, Oppo Enco Air5s（星光版）, Oppo Enco Buds, Oppo Enco Buds2, Oppo Enco Buds2 Pro, Oppo Enco Buds3, Oppo Enco Buds3 Pro, Oppo Enco Buds3 Pro+, Oppo Enco Buds3s, Oppo Enco Clip, Oppo Enco Clip2, Oppo Enco Free, Oppo Enco Free2, Oppo Enco Free2i, Oppo Enco Free3, Oppo Enco Free4, Oppo Enco Free4（丹拿版）, Oppo Enco M31, Oppo Enco M32, Oppo Enco M33, Oppo Enco Play, Oppo Enco Quiet, Oppo Enco R, Oppo Enco R Pro, Oppo Enco R2, Oppo Enco R3, Oppo Enco R3 Pro, Oppo Enco R4, Oppo Enco R5, Oppo Enco W11, Oppo Enco W31, Oppo Enco W31 Lite, Oppo Enco W51, Oppo Enco X, Oppo Enco X2, Oppo Enco X3, Oppo Enco X3i, Oppo Enco X3s, Oppo O-Free

</details>

<details>
<summary><b>Realme</b> (14 names)</summary>

Realme Buds Air 3, Realme Buds Air 3 Neo, Realme Buds Air 3S, Realme Buds Clip, Realme Buds Q2s, Realme Buds T01, Realme Buds T100, Realme Buds T110, Realme Buds T200 Lite, Realme Buds Wireless 2S, Realme Buds Wireless 3 Neo, Realme Buds Wireless 6, Realme Buds Wireless 6 Neo, Realme TechLife Buds

</details>

Another 23 Realme product IDs are known only by number. They, and Realme models missing from the list, use the layout most
Realme earbuds share; the Realme Buds Air 5 have their own. Unknown OnePlus and Oppo models get Off, Transparency and ANC
without levels, plus whatever they confirm.

## AirPods

| Models | Controls | Status |
|---|---|---|
| AirPods Pro, AirPods Max and other AirPods with ANC | Noise control, Adaptive where the model has it, what press and hold does, ear detection, battery, firmware version | 🧪 |
| Other AirPods | Ear detection, battery, firmware version | 🧪 |

Amplura controls AirPods through macOS, so it doesn't open a connection of its own. Nobody has reported on a real pair yet.
macOS doesn't let other apps change Conversation Awareness, Personalized Volume and Spatial Audio. You find them in System
Settings while the AirPods are connected.

## Other brands

| Model on real hardware | By | What was tested |
|---|---|---|
| Galaxy Buds Pro | [@amarsakore](https://github.com/amarsakore) | Noise control and its strength, battery, with one bud in and both, and beside a second pair |

Nobody has reported on the other brands with real hardware yet.

| Brand | Models | Status |
|---|---|---|
| Samsung | Galaxy Buds, Buds+, Live, Pro, 2, 2 Pro, FE, Core, 3, 3 Pro, 3 FE, 4, 4 Pro and On | ✅ Galaxy Buds Pro; 🧪 with recordings from 8 others; 📄 the rest |
| Sony | WF, WH and WI models, LinkBuds and ULT Wear that use Sony's phone app | 🧪 with 4 recordings, WH-1000XM3 and WF-1000XM5 among them; 📄 the rest |
| Soundcore | Life Q30, Q35, Tune, Tune Pro, 2 Neo, Note 3, Note 3S, P2 Mini, P3, A2 NC, Dot 2 NC, Dot 2S; Liberty 2 Pro+, Air 2 Pro, 3 Pro, 4, 4 NC, 4 Pro, 5; Space A40, One, One Pro, Q45, 2; A20i, AeroClip, C30i, C50i, P30i, P31i, P40i, Q11i, Q20i, Sleep A30, Sport X20, V20i, Vortex | 🧪 with 24 recordings; 📄 the rest |
| Huawei, Honor | FreeBuds, FreeClip, FreeLace Pro, Honor Earbuds | 📄 |
| Nothing, CMF | Ear (1), (2), (stick), (a), (open), Ear, Headphone (1); CMF Buds, Buds Pro, Buds 2, Headphone Pro | 🧪 Ear (2) and CMF Headphone Pro; 📄 the rest |
| Xiaomi, Redmi, Poco | Buds that use the Xiaomi Earbuds app | 📄 and login checked against known answers |
| Bose | QuietComfort, QC Ultra, QC35, Noise Cancelling 700 | 🧪 QC Ultra headphones; 📄 the rest |
| Sennheiser | Momentum 4, Momentum True Wireless 4, Accentum, HDB 630; Momentum 3 (noise control only) | 🧪 Momentum True Wireless 4; 📄 the rest |
| Boat | Airdopes and others with a Bluetrum chip | 🧪 Airdopes Plus; most other models get the basics |
| JBL | Tune Buds 2, Tune Flex 2 | 📄 |
| Jabra | Evolve 65, Evolve2 55, Evolve2 65 | 📄 |
| EarFun, SoundPeats | Models with a Qualcomm chip | 📄 |
| Moondrop | Space Travel | 📄 |
| 1More | SonoFlow, SonoFlow SE | 📄 |
| Ugreen | HiTune Max5c | 📄 |
| Baseus | Bowie MC1 | 📄 |

The [README](../README.md#works-with) lists which controls each brand gets.

## Everything else

Any other Bluetooth earbuds or headphones, and any model above whose controls don't answer:

- battery, from Google Fast Pair (left, right, case, charging) or from macOS (often one level, sometimes none)
- the Mac's sound output, switched to them in one click
- Release to phone and Use on this Mac
- Disconnecting them from this Mac

The first three were tried on OnePlus Buds 4 with their own driver switched off. Amplura doesn't treat Bluetooth speakers and car
stereos as earbuds.
