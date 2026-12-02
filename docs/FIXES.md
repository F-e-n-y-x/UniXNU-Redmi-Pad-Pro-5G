# macOS 27.3 on ruan: problems, causes and fixes

Updated 2026-12-02. Each entry: symptom → cause → fix (file) → how it was verified. "Open" means the cause is known but there
is no fix yet. Kernel builds referenced here (k12–k18) are RAM boots via `fastboot boot`; nothing is flashed.

## Fixed

### Dock / app icons show a checkerboard of white tiles
![before](img/dock-before-2026-11-30.png)
![after](img/dock-after-2026-11-30.png)
- **Cause:** the GPU's `RBBM_NC_MODE_CNTL` (A7xx, reg 0x0534) resets to `0x1` = 8-channel macrotile mode and was never
  programmed, while the Metal glue told Turnip `macrotile_mode = 0` (4-channel). Turnip's CPU tiled uploads
  (`fd6_tiled_memcpy.cc` `block_x/y_xormask`, used by VK_EXT_host_image_copy = Metal `replaceRegion`) then put every other
  block in the wrong place.
- **Fix:** `unixnu-ruan-macos/package/RuanGpuPower.c` writes `RBBM_NC_MODE_CNTL = 0` (boot-arg `adreno-mt=0|1` overrides) and
  `RuanAdrenoGlue.cpp` reports the same value to Turnip. Register added in `RuanA710Regs.h`, allowed in `gpu_s3_writable`.
- **Verified:** USB fullshot + user, 2026-11-30 (k13). The boot log prints `gpu: RBBM_NC_MODE_CNTL reset 0x00000001`.
- Not the cause: the highest bank bit. Android KGSL reports **hbb 14** on ruan (LPDDR4X); 14 and 15 looked the same. Default is
  now 14 (`adreno-hbb=13..16` overrides).

### Kernel resets to fastboot at the GPU zap-shader load (`zap scm init_image ...`)
- **Cause:** a set of GopFramebuffer (`NativeLegacyDisplay.cpp`) edits made on 2026-11-27 (live rotation, DPU constants,
  resolution clamp, external-display flag). Bisect: k10 with them resets, k11 without them boots.
- **Fix:** `unixnu-core-macos/10-GopFramebuffer.patch` is the known-good display code plus two opt-in switches (below). The
  reverted 2026-11-28 versions are in git history (commit bb2d049) for porting one at a time.

### System freezes, apps take very long, ~90 processes/s started and killed
- **Cause:** memory pressure: daemons killed with reason `JETSAM / MEMORY_IDLE_EXIT` and relaunched on demand (tccd ×440 in
  20 s), fed by `iconservicesagent` crashing every 10 s plus ~2–3 GB of GPU buffers.
- **Fix:** with the icon fix and the k14+ kernels the storm no longer starts (exec count ~1.4k after 15 min instead of 90k).

### Boot never reaches the desktop (WindowServer not started, `securityd` waits 120 s)
- **Cause:** the boot-arg `-timesync_bringup` was dropped to fit the command line.
- **Fix:** keep `-timesync_bringup`. The kernel command line limit is **1000 bytes**: `unixnu payload` refuses longer lines,
  so drop something else (e.g. `exec-log=1`).

### Data image build fails: `cp: cannot create regular file ... 'Tell "Finder".scpt': Invalid argument`
- **Cause:** the Data template has names with `"`, `<`, `>`; NTFS cannot store them.
- **Fix:** build the Data image on ext4 (here: the `apple-trees.ext4` loop image), never on the NTFS work disk.

### Metal plugin changes have no effect
- The plugin macOS loads is **`/Library/GPUBundles/NativeAdrenoMetal.bundle`** in the Data volume (+ `NativeAdrenoMetal.publish`),
  not `/System/Library/Extensions` (27.3's trusted-bundle check refuses that copy alone). Rebuild the Data image and add the new
  bundle's CDHashes to `trust.bundle`.

### Touch lands in the wrong place in landscape (`fb-rotate=1`)
![landscape desktop](img/landscape-desktop-2026-12-02.png)
- **Cause:** the touch was rotated twice. `RuanTouch.c` `touch_orient()` already turns every touch by the display rotation, and
  `NativeHidInput.cpp` `pointerSend()` turned it again, so a tap in the top-left corner landed bottom-left.
- **Fix:** the second rotation was removed from `pointerSend()`; the USB command `touch.rot` shows the raw and final position.
- **Verified:** user + `touch.rot` (raw 9076,3336 -> final 9757,5379, scaling only), 2026-12-02.
- Superseded on 2026-12-02 by WindowServer rotation (below); `fb-rotate=1` is no longer needed.

## Fixed on 2026-12-02 (patches: [patches/2026-12-02/](../patches/2026-12-02/))

### Landscape lags and tears
- **Cause:** `fb-rotate=1` turned every frame on the CPU (copy + rotate per swap), so frames were slow and torn.
- **Fix:** WindowServer rotates on the GPU. `ruan-rot` / Ruan Fixes call `SLSSetDisplayRotation(90)`; the framebuffer publishes
  `SupportsRotation`/`IOMFBSupportsRotation`=false and `IOMFBDisableFlip`=true so CoreAnimation composes already-rotated portrait
  frames itself (patch 08). The driver does no rotation copy (`copies=0`).
- **Verified:** user, k30 (2026-12-02 ~16:40) and k32 (from the Ruan Fixes menu).

### Frozen picture after rotating
- **Cause:** the swap validator required a full-panel destination rect. After a WindowServer rotation CA sends the full portrait
  frame with a smaller dest rect (e.g. 34,103 1532x2451); the validator refused it (k25: accepted 13, rejected 1756, reason 3).
- **Fix:** accept a full-frame source with a dest rect inside the panel (patch 08; refusal reasons are now logged as `NLD swap`).
- **Verified:** k29/k30, smooth landscape, swaps accepted.

### Touch rotated twice under WindowServer rotation
- **Cause:** once WindowServer rotates the display it also rotates the absolute pointer; the kernel turned it again via
  `ruan-touch-rotate`.
- **Fix:** the kernel only logs `ruan-touch-rotate` (boot-arg `ruan-touch-follow=1` restores the old behaviour), patch 08; plus the
  earlier `NativeHidInput.cpp` double-rotation removal, patch 01.
- **Verified:** user, k30: landscape touch correct.

### GPU hangs at the zap shader after a warm reboot
- **Cause:** the zap metadata page sat at 0x80D00000, which is also the USB CDC debug DMA arena; USB traffic overwrote the
  metadata before the secure monitor read it.
- **Fix:** metadata page moved to 0x80D40000 (reserved HLOS memory below 4 GiB, ramoops record 1), patch 02.
- **Verified:** k25 and later come up after warm reboots.

### CPU never idles (battery drain, heat)
- **Cause:** with `SIGPdisabled` kept, `cpu_idle` spun on every core: ~2.1e9 refused SIGPs, 0 WFI, -1317 mA (baseline).
  SGIs (self-IPI) are in fact delivered on ruan, so a core can sleep in WFI and be woken.
- **Fix:** timer-bounded WFI in xnu `cpu_idle` (`ruan-idle-wfi-us=10000`) + `armcpu-self-ipi=1` as default boot-args, SPMI lock in
  BootReset, USB `idle`/`sgi.probe`/`ipi` commands (patches 03-07).
- **Verified:** k26 idle ladder: cores in WFI, current down. Ruan Fixes Low Power (cpu cap 1200 MHz, idle 20 ms): -480 mA at 38%
  on PC USB.

### No vsync at 60 Hz
- **Cause:** `NativeLegacyDisplay.cpp` published the refresh properties only for `hz>60`, so at exactly 60 Hz nothing was
  published (found in lss717 b09da59).
- **Fix:** `hz>=60` (patch 08). **Verified:** k32 and later boot with it; frame pacing not measured yet.

### Settings > Displays has no Rotation row for the built-in panel
- **Cause:** a macOS rule, not a bug: built-in panels never get the Rotation row unless already rotated. "Built-in" is decided by
  `SLSDisplayStatusQuery(id,5)`, not `IODisplayIsBuiltIn`; a real `external` key on the framebuffer loses the main display.
- **Fix:** rotation lives in the Ruan Fixes menu-bar app ([RUAN-FIXES.md](RUAN-FIXES.md)). **Verified:** user, k32.

### GPU clock (checked, not a problem)
- `gpu.clk` (patch 09): PLL0 L=0x4C alpha 0x7555 = 1468 MHz, gfx3d div 3 = **734 MHz measured** (734002 kHz). The GMU already
  programs it, so the "PLL left at 295 MHz" problem seen on POCO X6 does not apply. Optional boost `ruan-gpu-mhz=940` is untested.

## Open (2026-12-02)

### Changing the resolution freezes the display
- **Cause (known):** scaled modes need a hardware scaler (Macs use DCP). With `IOMFBScalingLimits` 4/4 CA sent 1920x3072 to be
  scaled into 1600x2560; with 1/1 (patch 08) it sends an unscaled smaller surface (1598x998 dest 1,781, or 1532x2451 dest 34,103),
  which the validator still refuses. The Ruan Fixes "safe resolution" froze too (k33).
- **Next:** accept sub-rect frames with an offset copy/letterbox; proper fix = DPU QSEED3LITE scaler. Until then: do not change the
  resolution.

## Hardware facts (measured on the tablet)
- **USB is USB 2 only.** The SS lanes are not routed: with the QMP PHY enabled through a patched dtbo, both plug orientations
  and both lanes ended in LTSSM `SS.Disabled` at 480M. Qualcomm's own Parrot (SM7435/SM6450) DTs disable SuperSpeed too.
  No DisplayPort over USB-C.
- GPU: Adreno 710, chip id `0x07010000`, UBWC 4, hbb 14, min access 32 (KGSL `IOCTL_KGSL_DEVICE_GETPROPERTY`).
- Touch/panel: Novatek NT36532 over SPI, Xiaomi "N83" BOE panel (C-PHY video mode). Wi-Fi/BT: WCN6750.
- SGIs (self-IPIs) are delivered (USB `sgi.probe`), so WFI idle with self-IPI wake works.
- Accelerometer and light sensor are NOT on the AP: BMI3x0/ICM4x6xx and STK3BCx sit on the ADSP sensor core (SSC, I3C/I2C).
  Reaching them needs ADSP boot + GLINK/QRTR + FastRPC + the SSC QMI client (plan with audio, weeks of work).
- Core 2 does start; the apparent failure is an ArmCpu step-counter race (2-line fix known, not applied yet).
- Hypervisor: Gunyah with `gh-watchdog`. Type-C/PD/charger are owned by the ADSP (pmic_glink UCSI).

## Open
- **Slow app launch:** every Metal client holds **two 64 MiB GPU buffers** from start-up (driver size classes: 38 × 64 MiB
  for 19 clients), allocated and wired before the window appears. Capping metal2vulkan's `gpu_pools::device_share` (heap/64)
  did NOT change them, so they come from elsewhere. Next: log the call stack of BOs ≥ 32 MiB. Launches also hit many 5 s
  `mach_msg` timeouts (WallpaperAerials, secd, VTDecoderXPCService).
- **`iconservicesagent` aborts every ~10 s:** `MPSImageUnaryKernel.mm:335 "[%@ apply...] source may not be nil"` from
  `CIBlurProcessor`: CoreImage gets a nil texture from our Metal frontend.
- CPU idle: fixed 2026-12-02 (above).
- Rotation: fixed 2026-12-02 via WindowServer (above).

## Debug tools used (USB CDC terminal, `tools/ruan-usbdbg.py`, boot-arg `ruan-usbdbg=1`)
- `cmd status` (heartbeat: free/wired pages, `gpu=` MB of GPU buffers, exec/exit counts), `cmd cpu`, `cmd cpufreq`, `cmd gpu`,
  `cmd gpu.owners` (GPU memory per process + size classes), `cmd touch`, `dmesg`, `log`, `fullshot`, `ls`, `get`,
  `reboot-fastboot`.
- Crash reports on macOS are in `/Users/ruan/Library/Logs/DiagnosticReports` (fetch with `get`).
