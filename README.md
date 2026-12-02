# macOS on the Redmi Pad Pro 5G

**macOS 27.3 booting natively on a Snapdragon 7s Gen 2 tablet, with no Apple hardware.**

> Also see the iPadOS port of the same tablet: [`ipados` branch](https://github.com/F-e-n-y-x/UniXNU-Redmi-Pad-Pro-5G/tree/ipados) (reaches the home screen; shares most drivers).
> You are on the **`macos` branch**. Experimental research software: back up the device first, it replaces Android user data.

<p align="center">
  <img src="docs/img/desktop-k13-2026-11-30.jpg" alt="macOS 27.3 desktop on the Redmi Pad Pro 5G with the Dock, captured over USB" height="520"><br>
  <sub>macOS 27.3 on the tablet (framebuffer dump over USB, 2026-11-30). A Keyboard Setup Assistant window is open because no USB keyboard is attached.
  Three Dock slots still show a question mark: those apps have no icon yet.</sub>
</p>

The tablet is a Xiaomi Redmi Pad Pro 5G (codename `ruan`, Cortex-A78/A55, Adreno 710). Apple's macOS only ships as `arm64e`, which needs pointer
authentication (PAC) that this CPU does not have. This project builds a PAC-free XNU kernel, rewrites the userland to match, and adds
drivers for the tablet, so the stock macOS 27.3 system volume runs from the internal UFS storage.

## Status 2026-12-02

<p align="center">
  <img src="docs/img/landscape-desktop-2026-12-02.png" alt="macOS desktop in landscape on the Redmi Pad Pro 5G" width="80%"><br>
  <sub>Landscape desktop, rotated by WindowServer on the GPU (2026-12-02).</sub>
</p>

- **Smooth landscape:** WindowServer rotates on the GPU (no CPU copy); touch is correct in every orientation.
- **CPU idle:** cores sleep in WFI with a timer bound and self-IPI wake; Low Power mode measured at -480 mA (from -1317 mA spinning).
- **GPU hang after warm reboot** fixed (zap metadata moved off the USB DMA arena). GPU clock measured at 734 MHz (not the bottleneck).
- **[Ruan Fixes](docs/RUAN-FIXES.md)** menu-bar app: rotation, power modes, own on-screen keyboard (typing needs Accessibility).
- Open: changing the resolution freezes the display; Wi-Fi, sensors, audio. See [docs/FIXES.md](docs/FIXES.md).
- Patches: [patches/2026-12-02/](patches/2026-12-02/) · research: [docs/RESEARCH.md](docs/RESEARCH.md) · tools:
  [tools/ruan-fixes](tools/ruan-fixes/), [tools/ruan-rot](tools/ruan-rot/), [tools/host](tools/host/).

## Status at a glance

Last updated 2026-12-02. ✅ works · 🚧 in progress · ❌ not started

| Area | Status | Notes |
|---|---|---|
| Kernel, root on internal UFS, APFS | ✅ | PAC-free XNU 12377, 4 KiB pages, root on partition `sda22` |
| launchd, daemons, login | ✅ | Auto-login, no setup assistant |
| Desktop (WindowServer, Finder, Dock, menu bar) | ✅ | Metal on Adreno 710 through Turnip |
| Dock and app icons | ✅ | Fixed 2026-11-30 (GPU macrotile mode), see [docs/FIXES.md](docs/FIXES.md) |
| 8 CPU cores | ✅ | |
| Touch, brightness, battery readout | ✅ | Touch correct in portrait and landscape |
| Freezes under load | ✅ | Gone with the current kernel |
| USB | ⚠️ | USB 2 only: the tablet does not wire the SuperSpeed lanes. No host mode for keyboard or mouse yet |
| App launch speed | 🚧 | Slow: every app holds two 64 MiB GPU buffers (an 8 MiB cap is being tested) |
| `iconservicesagent` | 🚧 | Crashes every ~10 s (CoreImage gets a nil texture) |
| CPU idle, battery life | ✅ | Fixed 2026-12-02: cores sleep in WFI; Low Power mode in Ruan Fixes |
| Rotation, touch in landscape | ✅ | Fixed 2026-12-02: WindowServer GPU rotation from the Ruan Fixes menu, touch follows |
| Changing the resolution | ❌ | Freezes the display (no scaler yet): do not change it |
| Power and volume buttons | ⚠️ | Works, but can cause an early reset; off by default |
| Wi-Fi, audio, Bluetooth | 🚧 | Work in progress |
| Cameras, sensors, cellular | ❌ | |

<p align="center">
  <img src="docs/img/dock-before-2026-11-30.png" alt="Dock before the fix: checkerboard of white tiles" width="80%"><br>
  <img src="docs/img/dock-after-2026-11-30.png" alt="Dock after the fix: normal icons" width="80%"><br>
  <sub>The Dock before and after the GPU macrotile fix.</sub>
</p>
<p align="center">
  <img src="docs/img/about-this-mac-usb-2026-11-27.jpg" alt="System Settings About page and About This Mac" height="420"><br>
  <sub>System Settings → About and About This Mac (macOS 27.3, 1600x2560 panel, USB capture, 2026-11-27, before the Dock fix).</sub>
</p>

## Quick start (testers)

There is no installer yet. A test boot needs the tablet in fastboot, a Linux host on its USB port, and your own copy of the macOS 27.3
(`26C5035r`) restore image. Nothing from Apple is included here.

1. Unlock the bootloader and back up the tablet. Partition `sda22` (32 GiB, `unixnu`) holds the root; Android user data is repartitioned.
2. Build the kernel and boot set: `UFS=1 tools/build-macos-ramroot.sh`
3. Build the root image from your own restore files: `python3 tools/make-macos-ufs-root.py <extracted-files> unixnu-macos-root.img`
4. In fastboot: `fastboot flash unixnu unixnu-macos-root.img`, then `fastboot boot ruan-ramroot-usb-macos.img` (the kernel boots from RAM; only `unixnu` is flashed).
5. Watch the console over USB with `tools/live-log.sh macos`. A panic resets into fastboot after 15 s.

Keep `-timesync_bringup` on the kernel command line (limit 1000 bytes), or WindowServer never starts. Full details and the
build area layout are at the bottom of this page; the wipe and restore steps are in the `ipados` branch's [install guide](https://github.com/F-e-n-y-x/UniXNU-Redmi-Pad-Pro-5G/blob/ipados/docs/INSTALL.md).

## How it works

```
fastboot boot ─▶ UEFI ─▶ XNU 12377 (no PAC, patched) ─▶ launchd ─▶ WindowServer ─▶ Metal ─▶ Turnip ─▶ Adreno 710
                                  │                                                              │
        macOS system volume (APFS, pacstripped, ad-hoc signed) on UFS sda22                display engine
```

1. **Kernel without PAC:** XNU 12377 built as plain `arm64`; `tools/kc-nopac.py` rewrites the 250,332 PAC instructions in the kernel collection.
2. **Userland rewritten:** the dyld shared cache and system binaries are rewritten; the 2,114 instructions that cannot be rewritten go through a kernel trap emulator.
3. **Ad-hoc signing:** every rewritten binary is re-signed and its hash goes into an engineering trust cache.
4. **XNU fixes** for arm64e userland on a non-PAC kernel: chained fixups, shared-region slide, a 47-bit user address space, 16 KiB dyld fixup pages.
5. **Drivers:** UFS, touch, display, battery, backlight, CPU clocks and the GPU come from the iPadOS port.

Deeper background: [docs/macos-no-pac.md](docs/macos-no-pac.md), [docs/pac-workaround.md](docs/pac-workaround.md).

## Known issues

Every problem with its cause, fix and how it was checked is in **[docs/FIXES.md](docs/FIXES.md)**. Open items are listed in the table above.

## Help, or port it to another device

Most of the work is device-independent. A new device needs: a PAC-free kernel build, a board directory like `unixnu-ruan-macos/`
(device tree, drivers, patches), and a root image built with `tools/`. Start with [docs/next-steps.md](docs/next-steps.md) and
[docs/macos-ports-survey.md](docs/macos-ports-survey.md), then open an issue with your device and what you have tried.
Test reports and fixes for the open items are welcome.

## Legal

No Apple binaries, firmware or restore images are in this repository or distributed by it. You supply your own legally obtained macOS
restore image. No Qualcomm or Xiaomi firmware is included either. This is an independent research project, not affiliated with Apple, Xiaomi or Qualcomm.

## Details

### The problem: no PAC

macOS is built only for `arm64e`: every system binary uses pointer authentication, an ARMv8.3 feature. The tablet's Cortex-A78/A55
are ARMv8.2 and the hypervisor can't emulate PAC. Most PAC instructions are HINT no-ops on older CPUs; the rest (`AUT*`, `BRAA`,
`RETAA`, `LDRAA`, `PACGA`) are undefined and trap.

### The approach

1. **Kernel without PAC:** XNU 12377 (macOS 27.3, `26C5035r`) built as plain `arm64` with ruan's board patches.
2. **Kernel collection rewritten:** `tools/kc-nopac.py` rewrites the 250,332 PAC instructions in the prelinked collection.
3. **Userland rewritten:** the dyld shared cache and system binaries are rewritten (`unixnu-ruan-macos/package/pacstrip/`); the 2,114
   instructions that can't be rewritten are left to a kernel trap emulator.
4. **Ad-hoc signed root:** `tools/adhoc-resign.py` re-signs every rewritten binary and the dyld cache; their CDHashes go into an
   engineering trust cache (`amfi_get_out_of_my_way=1`).
5. **XNU fixes for arm64e userland on a non-PAC kernel:** arm64e chained fixups in the dyld pager and the shared-region slide
   (they stored signed pointers only under `ptrauth_calls`), a 47-bit user address space (xzone malloc maps at 455–512 GiB),
   16 KiB dyld fixup pages, and Darwin 26 `posix_spawnattr`. Patches in `unixnu-ruan-macos/patches/xnu-12377/`.

Background: [docs/macos-no-pac.md](docs/macos-no-pac.md) (research and blueprint), [docs/feasibility-research.md](docs/feasibility-research.md),
[docs/pac-workaround.md](docs/pac-workaround.md), [docs/scene-2026-11-13.md](docs/scene-2026-11-13.md).

### Boot log

Full details in [docs/first-boot.md](docs/first-boot.md). Boots 1–8 are RAM-only (`fastboot boot`). The UFS boots also flash the
macOS root to `sda22` (the iPadOS root there was backed up first).

| Boot | Result | Fix |
|---|---|---|
| 1 | UniXNU menu, then `'UniXNU' returned: Load Error` | wrong file-type field in the kernel collection (fileset subtype) |
| 2 | panic `arm_vm_init.c:1376` (contiguous-hint assert) | `use_contiguous_hint=0` |
| 3 | panic `recount_track_cpu_kind: element modified after free` | `ruan-recount-kind-index.patch` |
| 4 | through AMFI, IOKit and BSD init; panic on `_unsafe_kernel_text_initialized` | `ruan-no-ctrr-chosen.patch` |
| 5–7 | root mounted, launchd exec'd, AMFI kills it (unsigned) | `adhoc-resign.py` + trust cache |
| 8 | **launchd runs**; no dyld shared cache (7.1 GB, too big for RAM) | move the root to UFS |
| UFS 1–2 | NativeUfs starts on macOS, unaligned faults in its DMA buffers | aligned clears and copies, `-mstrict-align` |
| UFS 3 | root mounted from UFS; the cache is refused (`vnode is not SIP-protected`) | `lp-sip0=0x867` in the ADT |
| UFS 4–7 | cache maps; launchd SIGSEGV on a raw arm64e pointer | dyld pager and slide v3/v5 arm64e stores |
| UFS 8–9 | cache auth pointers still raw on 4 KiB parts | `ruan-shared-region-part-auth-store.patch` |
| UFS 10–14 | illegal VA, then `BUG IN LIBMALLOC: pointer range initial reservation failed` | (clamps tried, then dropped) |
| UFS 16 | **launchd runs its boot tasks**, then SIGABRT | 47-bit user VA, 16 KiB dyld fixups, pager deadlock fix (from UniXNU-sheng) |
| UFS 17 | **launchd spawns daemons**; the restore daemon exits without a restore host | the root: full OS volume next |

### Documentation

| Doc | What it covers |
|---|---|
| [docs/FIXES.md](docs/FIXES.md) | **Start here:** every known problem with its cause, the fix (file and boot-arg) and how it was verified; open issues with next steps |
| [docs/RESEARCH.md](docs/RESEARCH.md) | Research index 2026-12-02 with external references and licence notes |
| [docs/RUAN-FIXES.md](docs/RUAN-FIXES.md) | The Ruan Fixes menu-bar app: features, status, design rule |
| [docs/first-boot.md](docs/first-boot.md) | The boot log: every boot (RAM 1–8, UFS 1–17), what it showed, the cause and the fix |
| [docs/next-steps.md](docs/next-steps.md) | Prioritized roadmap from "launchd runs" to "desktop on screen", with the source of each fix |
| [docs/macos-ports-survey.md](docs/macos-ports-survey.md) | Other macOS-on-ARM / UniXNU ports and what each one contributes here |
| [docs/macos-no-pac.md](docs/macos-no-pac.md) | Research and blueprint: running arm64e macOS on a CPU without PAC |
| [docs/pac-workaround.md](docs/pac-workaround.md) | The PAC workaround in detail: kernel collection rewrite, pacstrip, trap emulator |
| [docs/feasibility-research.md](docs/feasibility-research.md) | Early feasibility study for native macOS on ruan |
| [docs/macos-sonoma-sequoia-port.md](docs/macos-sonoma-sequoia-port.md) | Older blueprint for macOS 14/15 (kept for reference) |
| [docs/scene-2026-11-13.md](docs/scene-2026-11-13.md) | Snapshot of the XNU / macOS-on-Android scene |
| [docs/agy-macos-no-pac-task.md](docs/agy-macos-no-pac-task.md) | The original task brief |
| [unixnu-ruan-macos/README.md](unixnu-ruan-macos/README.md) | The macOS board directory |

### Folder

| Path | Contents |
|---|---|
| `unixnu-ruan-macos/` | The macOS board dir (a fork of the iPadOS board `unixnu-ruan/` on [`main`](https://github.com/F-e-n-y-x/UniXNU-Redmi-Pad-Pro-5G/tree/main) plus the macOS changes; it lags the iPadOS drivers): `board.toml`, `configs/ruan_macos*_defconfig`, `patches/xnu-12377/` (`series` + `ufs.series`), `package/RuanMacUfs.cpp` (UFS root start), `package/pacstrip/`, `scripts/build-ruan-mac-ufs.py` |
| `unixnu-core-macos/` | Changes to the UniXNU checkout used for macOS, as patches (`apply.sh <UniXNU>`; commits in `COMMITS.txt`) |
| `tools/` | `build-macos-ramroot.sh` (kernel + boot set; `UFS=1` for the UFS root), `make-macos-ufs-board.sh` (UFS board variant), `make-macos-ufs-root.py` (the `sda22` image), `rebuild-macos-root.py`, `adhoc-resign.py` (ad-hoc signing + CDHashes), `cache-addr.py` (runtime address → cache library), `kc-nopac.py`, PAC and CPU-feature scans |
| `patches/2026-12-02/` | Numbered patches for the 2026-12-02 fixes (header in each: what, why, how verified; `experimental/` = untested) |
| `tools/ruan-fixes/`, `tools/ruan-rot/`, `tools/host/` | Ruan Fixes app and rotation tool sources (no binaries); host scripts (guard, test runner, landscape screenshot) |
| `docs/` | Boot log, next steps, ports survey, research |

Not in git (Apple binaries, large): the work trees `host-work/UniXNU-macos` and `host-work/UniXNU-ruan-macos` (live copies of
the two folders above), build outputs in `host-work/macos-build/out/`, the extracted restore files in `host-work/macos-extract/`
(recovery root, dyld cache, `unixnu-macos-root.img` for `sda22`), and logs in `host-work/logs/macos-ufs1/`.

### Run a UFS boot

```bash
tools/mount-host-work.sh                                    # after a PC restart
UFS=1 tools/build-macos-ramroot.sh                         # -> host-work/macos-build/out/ruan-ramroot-usb-macos.img
python3 tools/make-macos-ufs-root.py /root/unixnu-work/macos-extract /root/unixnu-work/macos-extract/unixnu-macos-root.img
# copy both images to the Pi 5 (tablet on its USB, in fastboot), then on the Pi:
fastboot flash unixnu unixnu-macos-root.img
fastboot boot ruan-ramroot-usb-macos.img
./live-log.sh macos                                              # live console; a panic resets into fastboot after 15 s
```

`ruan-panic-fastboot=0` keeps the panic on screen instead. To return to iPadOS, restore `sda22` from
`host-work/backups/` (steps in its README).

## Credits

[UniXNU](https://github.com/UniXNU): UniXNU-sheng (47-bit user VA, 16 KiB dyld fixups, Darwin 26 spawn attributes, the macOS Data
and boot-task work); darwin-lisa / Bergamota for the PAC-neutralisation approach; BxiiDN/macOS-Pad-6 for the SM8250 pacstrip work;
oosexgang/hakios-xnu-kernel (MIT) for the FIPS re-seal.

## System Report on the tablet (2026-12-02)
macOS 27.3 sees the Redmi Pad Pro 5G as a "MacBook Pro" (Mac17,11). Identifying IDs are blurred.

| | |
|---|---|
| ![Hardware](docs/img/system-report/01-hardware-overview.png) | ![Battery](docs/img/system-report/02-power-battery.png) |
| Hardware overview: 8 cores (4P+4E), 5.42 GB | Battery from our gauge driver (Condition fix pending) |
| ![Boot policy](docs/img/system-report/03-controller-boot-policy.png) | ![Wi-Fi software](docs/img/system-report/06-wifi-software.png) |
| Boot policy reported by the port | Apple Wi-Fi stack present (IO80211 1200.13.1), no interface yet |
| ![Extensions](docs/img/system-report/04-extensions.png) | ![IOKit families](docs/img/system-report/05-extensions-iokit-families.png) |
| Loaded Apple kernel extensions (incl. AppleMultitouchDriver) | IOKit families: GPU, HID, Skywalk, TimeSync, USB |
