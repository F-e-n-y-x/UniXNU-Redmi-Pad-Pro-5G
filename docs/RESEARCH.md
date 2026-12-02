# Research index (2026-12-02)

What we learned on 2026-12-02 and where it came from. Licence rule for this repo: **only our own code is committed.**
GPL/LGPL projects are read as reference only (ideas, register names, protocol facts), never pasted. BSD/MIT/ISC code may be
reused with its notice, but nothing from them is in this repo yet.

## Findings
| Topic | Finding | Status |
|---|---|---|
| Rotation | WindowServer can rotate via `SLSSetDisplayRotation` from userland (`tools/ruan-rot`); CA composes rotated frames when the framebuffer publishes `SupportsRotation`/`IOMFBSupportsRotation`/`IOMFBDisableFlip` | done (patch 08) |
| Built-in vs external | decided by `SLSDisplayStatusQuery(id,5)` (byte +435), not `IODisplayIsBuiltIn`; a real `external` key loses the main display | Ruan Fixes instead |
| Refresh-rate menu | needs >= 2 modes with different rates (`fb-rates=<hz>`, experimental patch) | untested |
| CPU idle | SGIs are delivered; timer-bounded WFI + self-IPI | done (patches 03-07) |
| GPU clock | GMU sets 734 MHz; POCO X6 "295 MHz" PLL problem does not apply | measured |
| vsync | refresh props were not published at exactly 60 Hz; reims-vgpu/DroidVM drive `note_vbl_ISR` per refresh | half done |
| Icons | AdrenoMetal e0d8c3c: IOSurface row-alignment selectors must answer 16 (nil texture in iconservicesagent) | next |
| Memory | `kern.maxvnodes` unset clips to 1024 (jetsam storm); Data RAM disk nearly full | next |
| Touch | TouchValid per finger, displayUUID at attach, lift-loss fix (ShengHidInput PR #8) | staged (experimental) |
| Gestures | pinch/3-4 finger without a real digitizer: VoodooInput MT2 simulator model | reference |
| Wi-Fi | phase 1: extend the Ethernet-style WifiNet like xiaomipad8pro; phase 2: native `IO80211Controller` (WTLWireless model, in-kernel 4-way handshake) | designed |
| Sensors | accel/light/mag sit on the ADSP SSC; needs ADSP + GLINK/QRTR + FastRPC + SSC QMI | planned with audio |
| System Report | GPU/Displays need IORegistry `model`/`gpu-core-count`; battery health needs Design/Max capacity + a serial | next |

## External references
| Project | Used for | Licence note |
|---|---|---|
| [watchthelight-labs/WTLWireless](https://github.com/watchthelight-labs/WTLWireless) | IO80211 front-end model, LQM events, supplicant | ISC / BSD-3-Clause-Clear parts; reference |
| [Arxusion/AirportMtkWlan](https://github.com/Arxusion/AirportMtkWlan) | IO80211 family on modern macOS | GPL-derived: reference only |
| [lenzhang/UniXNU-xiaomipad8pro](https://github.com/lenzhang/UniXNU-xiaomipad8pro) `docs/drivers/wifi.md` | Wi-Fi menu template on 27.3 arm64e | reference |
| [rafsanbasunia/ios-garnet](https://github.com/rafsanbasunia/ios-garnet) | same SoC family (SM7435): GPU PLL, BT, ADSP audio, battery | GPL: reference only |
| [steelbrain/reims-vgpu](https://github.com/steelbrain/reims-vgpu) | IOMobileFramebuffer replacement, vsync | GPL/LGPL: reference only |
| [Droid-VM/macOS-DroidVM](https://github.com/Droid-VM/macOS-DroidVM) | macOS 27 under Gunyah, vblank handling | BSD-2-Clause-Patent: copyable with notice |
| [acidanthera/VoodooInput](https://github.com/acidanthera/VoodooInput) | MT2 trackpad simulator (gestures) | GPL-2.0: reference only |
| [MiCode/Xiaomi_Kernel_OpenSource](https://github.com/MiCode/Xiaomi_Kernel_OpenSource) | gpucc-parrot.c / debugcc-parrot.c register values | GPL-2.0: values only |
| [UniXNU/AdrenoMetal](https://github.com/UniXNU/AdrenoMetal), UniXNU-sheng forks | upstream fixes (row alignment, touch, idle) | see each repo |

Do not use NootedRed/NootRX: their licence forbids derivative works and AI use.
