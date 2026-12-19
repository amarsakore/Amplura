# Supported devices

What works with which earbuds and headphones, and how it was tested. If yours isn't listed, it still gets the
[basics](#everything-else). To report how a pair works, [open a device report](https://github.com/amarsakore/BudsControl/issues/new/choose).

| Status | Meaning |
|---|---|
| ✅ Real hardware | Someone used the app with that model |
| 🔁 Shared protocol | The model is in the catalog and uses the same protocol as tested ones; no report yet |
| 🧪 Simulated | Tested against recorded messages or a simulated device; no report yet |
| 📄 Documented | Written from protocol documentation and checked with made-up messages; no report yet |

## OnePlus, OPPO and realme

The catalog has 128 models and variants, by product ID and Bluetooth name. It says which noise modes, levels and presets a
model has; the buds' own command list and answers decide the rest.

### Tested on real hardware

| Model | By | What was tested |
|---|---|---|
| OnePlus Buds 4 | [@amarsakore](https://github.com/amarsakore), [@artsemkniazeu](https://github.com/artsemkniazeu) | Everything the app offers, across releases |
| OnePlus Buds Pro 3 | [@Vikas1712](https://github.com/Vikas1712) | Switching to a phone and back, sound output ([#17](https://github.com/amarsakore/BudsControl/pull/17)) |
| realme Buds T500 Pro, Buds T310 | [@lsrik19](https://github.com/lsrik19) | Equalizer switching ([#11](https://github.com/amarsakore/BudsControl/pull/11)) |
| realme Buds Air 5 | [@krnya](https://github.com/krnya) | Found a noise-control fault on a real pair; the fix was checked against its recorded answers, not yet live ([#15](https://github.com/amarsakore/BudsControl/pull/15)) |

### 🔁 In the catalog

<details>
<summary><b>OnePlus</b> (30 names)</summary>

OnePlus Buds, OnePlus Buds 3, OnePlus Buds 3V, OnePlus Buds 4, OnePlus Buds Ace, OnePlus Buds Ace 2, OnePlus Buds Ace 3, OnePlus Buds Clip, OnePlus Buds N, OnePlus Buds Pro, OnePlus Buds Pro 2, OnePlus Buds Pro 2（轻享版）, OnePlus Buds Pro 2R, OnePlus Buds Pro 3, OnePlus Buds V, OnePlus Buds Z, OnePlus Buds Z2, OnePlus Bullets Wireless Z2, OnePlus Bullets Wireless Z3, OnePlus Bullets Wireless Z2 ANC, OnePlus Flow Buds, OnePlus Nord Buds 2, OnePlus Nord Buds 2r, OnePlus Nord Buds 3, OnePlus Nord Buds 3 Pro, OnePlus Nord Buds 3r, OnePlus Nord Buds 4, OnePlus Nord Buds 4 Pro, OnePlus Nord Buds CE, OnePlus Open Buds

</details>

<details>
<summary><b>OPPO</b> (57 names)</summary>

OPPO Enco Air, OPPO Enco Air 3i, OPPO Enco Air Lite, OPPO Enco Air2, OPPO Enco Air2 Pro, OPPO Enco Air2（新声版）, OPPO Enco Air2i, OPPO Enco Air3, OPPO Enco Air3 Pro, OPPO Enco Air3i, OPPO Enco Air3s, OPPO Enco Air4, OPPO Enco Air4 Pro, OPPO Enco Air4（新声版）, OPPO Enco Air4i, OPPO Enco Air4s, OPPO Enco Air5, OPPO Enco Air5 Pro, OPPO Enco Air5s, OPPO Enco Air5s（星光版）, OPPO Enco Buds, OPPO Enco Buds2, OPPO Enco Buds2 Pro, OPPO Enco Buds3, OPPO Enco Buds3 Pro, OPPO Enco Buds3 Pro+, OPPO Enco Buds3s, OPPO Enco Clip, OPPO Enco Clip2, OPPO Enco Free, OPPO Enco Free2, OPPO Enco Free2i, OPPO Enco Free3, OPPO Enco Free4, OPPO Enco Free4（丹拿版）, OPPO Enco M31, OPPO Enco M32, OPPO Enco M33, OPPO Enco Play, OPPO Enco Quiet, OPPO Enco R, OPPO Enco R Pro, OPPO Enco R2, OPPO Enco R3, OPPO Enco R3 Pro, OPPO Enco R4, OPPO Enco R5, OPPO Enco W11, OPPO Enco W31, OPPO Enco W31 Lite, OPPO Enco W51, OPPO Enco X, OPPO Enco X2, OPPO Enco X3, OPPO Enco X3i, OPPO Enco X3s, OPPO O-Free

</details>

<details>
<summary><b>realme</b> (14 names)</summary>

realme Buds Air 3, realme Buds Air 3 Neo, realme Buds Air 3S, realme Buds Clip, realme Buds Q2s, realme Buds T01, realme Buds T100, realme Buds T110, realme Buds T200 Lite, realme Buds Wireless 2S, realme Buds Wireless 3 Neo, realme Buds Wireless 6, realme Buds Wireless 6 Neo, realme TechLife Buds

</details>

Another 23 realme product IDs are known only by number. They, and realme models missing from the list, use the layout most
realme earbuds share; the realme Buds Air 5 have their own. Unknown OnePlus and OPPO models get Off, Transparency and ANC
without levels, plus whatever they confirm.

## Other brands

None of these has been used with the app on real hardware yet.

| Brand | Models | Status |
|---|---|---|
| Samsung | Galaxy Buds, Buds+, Live, Pro, 2, 2 Pro, FE, Core, 3, 3 Pro, 3 FE, 4, 4 Pro and On | 🧪 with recordings from 8 of them; 📄 the rest |
| Sony | WF, WH and WI models, LinkBuds and ULT WEAR that use Sony's phone app | 🧪 with 4 recordings, WH-1000XM3 and WF-1000XM5 among them; 📄 the rest |
| Soundcore | Life Q30, Q35, Tune, Tune Pro, 2 Neo, Note 3, Note 3S, P2 Mini, P3, A2 NC, Dot 2 NC, Dot 2S; Liberty 2 Pro+, Air 2 Pro, 3 Pro, 4, 4 NC, 4 Pro, 5; Space A40, One, One Pro, Q45, 2; A20i, AeroClip, C30i, C50i, P30i, P31i, P40i, Q11i, Q20i, Sleep A30, Sport X20, V20i, Vortex | 🧪 with 24 recordings; 📄 the rest |
| Huawei, Honor | FreeBuds, FreeClip, FreeLace Pro, Honor Earbuds | 📄 |
| Nothing, CMF | Ear (1), (2), (stick), (a), (open), Ear, Headphone (1); CMF Buds, Buds Pro, Buds 2, Headphone Pro | 🧪 Ear (2) and CMF Headphone Pro; 📄 the rest |
| Xiaomi, Redmi, POCO | Buds that use the Xiaomi Earbuds app | 📄 and login checked against known answers |
| Bose | QuietComfort, QC Ultra, QC35, Noise Cancelling 700 | 🧪 QC Ultra headphones; 📄 the rest |
| Sennheiser | MOMENTUM 4, MOMENTUM True Wireless 4, ACCENTUM, HDB 630; MOMENTUM 3 (noise control only) | 🧪 MOMENTUM True Wireless 4; 📄 the rest |
| boAt | Airdopes and others with a Bluetrum chip | 🧪 Airdopes Plus; most other models get the basics |
| JBL | Tune Buds 2, Tune Flex 2 | 📄 |
| Jabra | Evolve 65, Evolve2 55, Evolve2 65 | 📄 |
| EarFun, SOUNDPEATS | Models with a Qualcomm chip | 📄 |
| Moondrop | Space Travel | 📄 |
| 1MORE | SonoFlow, SonoFlow SE | 📄 |
| UGREEN | HiTune Max5c | 📄 |
| Baseus | Bowie MC1 | 📄 |

The [README](../README.md#other-brands) lists which controls each brand gets.

## Everything else

Any other Bluetooth earbuds or headphones, and any model above whose controls don't answer:

- battery, from Google Fast Pair (left, right, case, charging) or from macOS (often one level, sometimes none)
- the Mac's sound output, switched to them in one click
- Release to phone and Use on this Mac

These were tried on OnePlus Buds 4 with their own driver switched off. Bluetooth speakers and car stereos are left alone.
