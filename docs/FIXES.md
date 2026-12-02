# macOS 27.3 on ruan: problems, causes and fixes

Updated 2026-12-01. Each entry: symptom → cause → fix (file) → how it was verified. "Open" means the cause is known but there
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
- Still open: landscape via `fb-rotate=1` rotates every frame on the CPU, so it lags and tears; WindowServer-side rotation is next.

## Hardware facts (measured on the tablet)
- **USB is USB 2 only.** The SS lanes are not routed: with the QMP PHY enabled through a patched dtbo, both plug orientations
  and both lanes ended in LTSSM `SS.Disabled` at 480M. Qualcomm's own Parrot (SM7435/SM6450) DTs disable SuperSpeed too.
  No DisplayPort over USB-C.
- GPU: Adreno 710, chip id `0x07010000`, UBWC 4, hbb 14, min access 32 (KGSL `IOCTL_KGSL_DEVICE_GETPROPERTY`).
- Touch/panel: Novatek NT36532 over SPI, Xiaomi "N83" BOE panel (C-PHY video mode). Wi-Fi/BT: WCN6750.
- Hypervisor: Gunyah with `gh-watchdog`. Type-C/PD/charger are owned by the ADSP (pmic_glink UCSI).

## Open
- **Slow app launch:** every Metal client holds **two 64 MiB GPU buffers** from start-up (driver size classes: 38 × 64 MiB
  for 19 clients), allocated and wired before the window appears. Capping metal2vulkan's `gpu_pools::device_share` (heap/64)
  did NOT change them, so they come from elsewhere. Next: log the call stack of BOs ≥ 32 MiB. Launches also hit many 5 s
  `mach_msg` timeouts (WallpaperAerials, secd, VTDecoderXPCService).
- **`iconservicesagent` aborts every ~10 s:** `MPSImageUnaryKernel.mm:335 "[%@ apply...] source may not be nil"` from
  `CIBlurProcessor`: CoreImage gets a nil texture from our Metal frontend.
- **CPU never idles (battery, heat):** with `SIGPdisabled` kept, `cpu_idle` spins on every core (`sheng_idle_sigp_refused`
  ~3 M/s) and no IPIs are sent. `ruan-sigp-recover=1` was only tested without `-timesync_bringup`; retest.
- **Rotation:** `fb-rotate=1` boots a landscape desktop (CPU-rotated copy), but touch still maps as portrait.
  `NativeHidInput.cpp` now rotates the touch-pointer coordinates, but touches seem to take another path; next: log the rotation
  value and coordinates in the USB `touch` status. The Settings > Displays Rotation menu is gated by CoreDisplay's
  `kCGDisplaySupportsRotation`; `CGXSetDisplayRotation` needs the framebuffer's `IOFBProbeOptions` transform bit → test switch
  `fb-probeopts=<n>` (untested). `fb-external=1` (IODisplayIsBuiltIn=false) leaves WindowServer on the text console.

## Debug tools used (USB CDC terminal, `tools/ruan-usbdbg.py`, boot-arg `ruan-usbdbg=1`)
- `cmd status` (heartbeat: free/wired pages, `gpu=` MB of GPU buffers, exec/exit counts), `cmd cpu`, `cmd cpufreq`, `cmd gpu`,
  `cmd gpu.owners` (GPU memory per process + size classes), `cmd touch`, `dmesg`, `log`, `fullshot`, `ls`, `get`,
  `reboot-fastboot`.
- Crash reports on macOS are in `/Users/ruan/Library/Logs/DiagnosticReports` (fetch with `get`).
