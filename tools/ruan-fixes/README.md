# Ruan Fixes

A menu-bar app with fixes that macOS does not provide on this hardware (Redmi Pad Pro 5G, macOS 27.3 port). It is only a fallback.
If the system's own feature works, the app hides its copy and leaves the system's version alone. Every feature can be switched off.
v1 (rotation menu) is verified on the tablet. The v2 items and the built-in keyboard below are only compile-checked so far.

## Features (v1)

- **Rotation** (Standard / 90° / 180° / 270°, with a checkmark from `CGDisplayRotation`). It calls `SLSSetDisplayRotation`
  through dlsym, like `../ruan-rot`. It reads the angle back 2 s later without blocking, then sets `ruan-touch-rotate` on
  NativeLegacyDisplay so touch follows.
  - The items appear only while System Settings cannot rotate the display. That is the case when the display is built-in, or
    when `kCGDisplaySupportsRotation` (from `SLSCopyDisplayInfoDictionary`) is not true. Otherwise the menu shows "Rotation:
    use System Settings > Displays".
  - The last manual choice is saved. At login, 3 s after start, it is re-applied, but only if the display is not already at that
    angle and System Settings is not handling rotation itself.
- **Auto-rotate** (default off) with **Smoothing**:
  - The new orientation must hold for 0.5, 1 or 2 s before the display rotates.
  - **Lock while touching** (default on): while the primary button or a finger is down, the hold timer restarts.
  - Logic is in `orient.h`:
    - The orientation is read from the gravity vector.
    - A new sector only counts once the tilt is 20° past its 45° edge (hysteresis).
    - The app ignores the sensor while the tablet lies within about 30° of flat.
  - With no sensor, the item is shown disabled as "Auto-rotate (no sensor yet)".
- **Features** submenu: Rotation menu (on), Restore rotation at login (on), Auto-rotate (off).
- **About / Status**: shows the rotation (current and saved), display size, built-in or external, whether System Settings
  offers rotation, the SkyLight symbol, and the sensor state with its last gravity sample.
- If SkyLight or one of its symbols is missing, the app does not crash; the item says so instead. The log is
  `/Users/Shared/ruan-fixes.log`, because `/var/log` and `~/Library/Logs` did not work on the tablet.

## Features (v2)

Each one is a toggle in **Features**; the defaults are conservative (only menus that act when chosen are on).

- **On-screen keyboard**: shows/hides the keyboard. The state is saved (`KeyboardShown`) and re-shown at login.
  - **Built-in keyboard** (Features, on by default): our own keyboard. Apple's Accessibility Keyboard does not appear on this
    port, neither from this app nor from System Settings > Accessibility > Keyboard, so the app draws its own.
    - A borderless `NSPanel` with `NSWindowStyleMaskNonactivatingPanel` at `NSStatusWindowLevel`. It never becomes key or main,
      `acceptsFirstMouse` is YES and `hidesOnDeactivate` is NO, so touching it does not activate Ruan Fixes. The app you type
      into keeps focus. It is shown with `orderFrontRegardless`, on all Spaces.
    - Docked at the bottom of the screen's visible frame, full width. It docks again on every show and on every screen change
      (rotation). The top bar has three parts: drag it to move the panel (double-tap to dock it again), **⇕ size** changes the
      height with the bottom edge fixed (saved as `KeyboardHeight`, at least 44 pt per row, at most 60% of the screen), and
      **hide ▾** hides it and saves `KeyboardShown` = off.
    - Layout: `tab qwertyuiop ⌫ / ⇪ asdfghjkl' return / ⇧ zxcvbnm,./ ⇧ / esc ⌃ ⌥ ⌘ 123 space ← ↑ ↓ →`. **123** switches to
      digits and all the other ASCII symbols; **ABC** switches back. Shift, Ctrl, Option and Cmd are one-shot: tap the key,
      then the next key gets the modifier, then it is released (tap again to cancel). Caps (⇪) is a toggle for letters. The key
      under the finger is highlighted. ⌫ and the arrows repeat while held: the first repeat after about 0.5 s, then every 70 ms.
    - Typing: `CGEventCreateKeyboardEvent` with the US ANSI key code (`keymap.h`, checked against HIToolbox `Events.h` by the
      host self-test) and `CGEventSetFlags`, posted to `kCGHIDEventTap`. Plain characters also carry
      `CGEventKeyboardSetUnicodeString`, so text does not depend on the keyboard layout. With Ctrl, Option or Cmd armed, the
      string is left out and the system maps the key code, which is what shortcuts and Option characters need. Arrows carry
      the Fn and NumericPad flags, like the hardware keys.
    - Posting needs Accessibility permission. Without it, keys post nothing (no crash, no hang), and the bar says "Typing needs
      Accessibility permission: tap here to open Settings". Tapping that line asks the system for the permission
      (`AXIsProcessTrustedWithOptions`) and opens Privacy & Security > Accessibility. The menu shows the same hint.
  - Built-in keyboard off: the v2 path. It shows the system's Accessibility Keyboard by writing `virtualKeyboardOnOff` in
    `com.apple.universalaccess` (the key System Settings uses; the write may be refused by TCC). It also launches or quits
    `/System/Library/CoreServices/AssistiveControl.app` (or `/System/Library/Input Methods/Assistive Control.app`) without
    activating it. If neither app exists, the item says so. Switching the toggle while a keyboard is shown swaps it for the other one.
- **Show keyboard when typing** (off): an AXObserver on the frontmost app's `AXFocusedUIElementChanged`. AXTextField, AXTextArea
  or AXComboBox shows the keyboard (the built-in one or the system one, as chosen above). Leaving them hides it, but only if
  this feature showed it. Our own process is never observed: the app's alerts would otherwise hide the panel. Needs
  Accessibility permission.
- **Right-click by long-press** (off): a session CGEventTap holds each left-button down. Held for 600 ms or more without
  moving more than 10 px, it becomes a right click and the rest of that touch is swallowed. Otherwise the held down is replayed,
  followed by the drag or up event, all through CGEventPost so they stay in order. Touches on the built-in keyboard panel pass
  straight through, so keys get the real down and key repeat works. Needs Accessibility permission. Without it,
  the menu shows "Needs Accessibility permission: open Settings…" (Privacy & Security > Accessibility).
- **Take screenshot / Screenshot (selection)**: `/usr/sbin/screencapture [-i] ~/Desktop/Screenshot <date>.png`.
- **Resolution**: lists only the modes whose backing pixel size equals the panel, either way round: the mode flagged native
  (`kDisplayModeNativeFlag`), or 1600x2560 if none is flagged. That covers the native mode, its rotation and its HiDPI modes.
  Choosing one calls `CGDisplaySetDisplayMode`. Scaled modes are counted and shown as "not supported yet", because they freeze
  our display driver.
- TCC: the Accessibility grant is tied to the ad-hoc CDHash, so grant it again after each rebuild (also for this build's new
  CDHash, or the built-in keyboard cannot type). screencapture may need
  Screen Recording permission. Info.plist now has `NSAppleEventsUsageDescription` for the restart event to loginwindow.
- **Battery**: level, voltage, current, temperature (if published), and power/charging state from the `IOPMPowerSource`
  registry entry (HakiosBattery.cpp).
- **Power mode**, **Restart into Android / fastboot**, **Touch mode**, **USB mode**: these appear only when the kernel
  publishes `RuanTune` (see below). Each item appears only if its key is in `RuanTune.caps`.
  - Power mode: Balanced (the boot state: sent as `idle-us` 0 = boot value, `cpu-cap-mhz` 0, `bl-cap-pct` 100, only after another mode was applied), Low Power (`idle-us` 20000, `cpu-cap-mhz` 1200, `bl-cap-pct` 70).
    Performance stays greyed until the kernel can change the GPU clock at runtime.
  - **Follow macOS Low Power Mode** (on) maps the system's own Low Power Mode (`NSProcessInfo.lowPowerModeEnabled`, which
    `pmset lowpowermode` and System Settings > Battery set) onto our Low Power profile. Our menu only adds what the system lacks.
  - Restart into fastboot: the kernel writes "bootloader" into the PMIC reboot-reason cell, then the app asks loginwindow for a
    normal restart (`kAERestart`), so apps quit and the disks are synced. Restart into Android is the same normal restart without
    the mark. That only reaches Android if the board's default boot is Android, which is the case while macOS is RAM-booted.
  - Touch mode (remembered, re-applied at login) and USB mode (not remembered, with a warning) are app-side ready. The kernel
    does not offer them yet: see "What is not done" below.

## Kernel side: `kernel/ruan-tune.patch` (staged, not applied)

`patch -p1 --dry-run` against your UniXNU-ruan-macos checkout passes. The kernel side is not compiled yet: the build
reads `kits/ruan/`, which is assembled from `package/`.

- `RuanBacklight.cpp` (RUAN_MACOS only): it publishes `RuanTune` = {caps, idle-us, cpu-cap-mhz, bl-cap-pct} and accepts
  `{"ruan-tune": {...}}` through its existing `setProperties`. A request with any out-of-range value is refused whole, before
  anything changes.
- The keys:
  - `idle-us` (0 = boot value, or 1000-50000): sets `ruan_idle_wfi_us`.
  - `cpu-cap-mhz` (0 = boot vote, otherwise >= 300): calls the new `ruan_cpufreq_cap` in `RuanCpuFreq.c`, which re-votes each
    EPSS domain with the highest non-turbo row at or below the cap.
  - `bl-cap-pct` (10-100): scales the SY7758 ceiling (`s_hw_max`) from its boot value and re-sends the current level.
  - `reboot-reason` = "bootloader": calls `boot_reset_mark_bootloader`. Only the console user may set it
    (kIOClientPrivilegeLocalUser).
- Every target is a weak import, so anything missing drops out of `caps`. Nothing changes unless the app sends a key.

What is not done:

- **GPU MHz at runtime**: `ruan-gpu-mhz` is applied once at GMU boot (RuanGpuPower.c perf table). A runtime change needs a GMU
  DCVS vote through HFI, so Performance mode is greyed out until then.
- **Touch mode "mouse"** (NativeHidInput.cpp): the pointer reports are absolute. Relative motion needs a second relative-mouse
  report or device plus tap and drag logic. Not written; the app shows the submenu once `caps` has `touch-mode`.
- **USB host**: DWC3 GCTL PRTCAPDIR is defined in UsbDebugCdc.h (device = 2, host = 1). Flipping it is easy. But macOS's xHCI
  driver matches PCI or Apple's own USB nodes, not a bare DWC3 MMIO block, so a platform xHCI nub or driver would be needed. VBUS
  is owned by the ADSP/PMIC (pmic_glink), so use a powered hub. Not written; the app shows the submenu once `caps` has `usb-mode`.

Settings are in the `com.ruan.fixes` defaults domain under these keys:

| Key | Meaning |
|---|---|
| `Rotation` | Saved angle, -1 for none |
| `RotationMenu` | Rotation menu feature on or off |
| `RestoreAtLogin` | Restore rotation at login on or off |
| `AutoRotate` | Auto-rotate on or off |
| `Hold` | Hold time in seconds |
| `LockWhileTouching` | Lock while touching on or off |
| `KeyboardMenu`, `KeyboardShown`, `KeyboardWhenTyping` | Keyboard item, saved keyboard state, show when typing |
| `BuiltinKeyboard`, `KeyboardHeight` | Use the built-in keyboard panel (on) instead of the Accessibility Keyboard; its height in points (290) |
| `LongPressRightClick`, `ScreenshotMenu`, `ResolutionMenu`, `BatteryDetails`, `RestartMenu`, `PowerMenu` | v2 feature toggles |
| `FollowLowPowerMode`, `PowerMode` | Follow the system's Low Power Mode; saved mode (`balanced`/`low`) |
| `TouchMode` | `touch` or `mouse`, re-applied at login when the kernel offers it |
| `AutoRotateMirror` | Swaps 90 and 270 if the sensor's handedness turns out reversed; there is no menu item for it |

## Why a single Mach-O, not a .app

`adhoc-resign.py` only rehashes the code pages. It does not seal an Info.plist or resources (the special slots), and the Data
hook signs `private/var/ngpu/bin` file by file into `oslog.cdhash`. A bundle would need CodeResources and a bound Info.plist,
which our ad-hoc trust-cache path does not produce.

So `ruan-fixes` is one arm64 Mach-O with `Info.plist` linked into `__TEXT,__info_plist`, where the page hashes cover it. That
plist sets `CFBundleIdentifier` to com.ruan.fixes, `LSUIElement`, and `LSMinimumSystemVersion` 26.0. `NSBundle` and
`NSUserDefaults` pick it up, and the app also sets the Accessory activation policy, so it has no Dock icon. The LaunchAgent
`com.ruan.fixes.plist` starts it in the Aqua session with RunAtLoad, `KeepAlive = {Crashed: true}` (choosing Quit in the menu
stops it for the session) and ProcessType Interactive. The startup log line shows the bundle id it got.

## Build

    ./build.sh      # -> ruan-fixes (arm64, ad-hoc signed) + ruan-fixes.cdhash

The script:

1. Runs the host self-test `orient-test.c` (orient.h and the key codes in keymap.h).
2. Builds `ruan-fixes.m` with `/opt/unixnu-linux/llvm/bin/clang`, using `-target arm64-apple-macos26.0 -Wall -Wextra -Werror
   -fobjc-arc` and ld64.lld. The SDK is the same `/tmp/ruan-rot-sdk` that `../ruan-rot/build.sh` unpacks.
3. Re-signs the binary with `macos/tools/adhoc-resign.py`.

Checked on the build:

- arm64 MH_EXECUTE, minos 26.0, sdk 26.5.
- Links only SDK libraries: AppKit, Foundation, CoreGraphics, CoreFoundation, IOKit, ApplicationServices, libobjc and libSystem. SkyLight and the
  IOHIDEventSystemClient calls are dlsym only.
- Re-signing is idempotent, so the CDHash the Data build writes equals `ruan-fixes.cdhash`.
- Current build (built-in keyboard): CDHash `d2bf4f88bedee89981323b8030eb1e9b8dae9d74`.

## Into the Data image

1. Apply the hook from the repo root: `git apply macOS/staged/ruan-fixes/make-macos-data.ruan-fixes.patch`. It goes right after
   the RUAN_ROT block; `git apply --check` passes against the current file.
2. Build Data with `RUAN_FIXES=1`. Use `RUAN_FIXES_DIR=` if the files live somewhere else.

The hook writes `/private/var/ngpu/bin/ruan-fixes` and `/Library/LaunchAgents/com.ruan.fixes.plist`. The existing re-sign of
`bin_dir` then adds the CDHash to `OUT_DIR/oslog.cdhash`, which goes into the trust bundle. Using it alongside `RUAN_ROT=1` is
fine: the two do not conflict, and ruan-rot's watch-file stays usable from the shell.

## Sensor support later

The tablet's accelerometer sits behind the Qualcomm ADSP sensor hub, and macOS has no driver for it yet. The app looks for a
source in this order:

1. **HID**: an IOHIDEventSystemClient service with PrimaryUsagePage/PrimaryUsage `0xff00/3` (Apple SPU accelerometer) or
   `0x20/0x73` (HID sensor page, 3D accelerometer). The app reads `kIOHIDEventTypeAccelerometer` (13) events and asks for a
   100 ms ReportInterval. An unentitled client may not see any services; that just counts as "no sensor".
2. **RuanAccel**: an IORegistry service named `RuanAccel` with a property `ruan-accel` that holds an array of 3 numbers (x, y, z).
   The app polls it at 10 Hz. This is the simplest thing for a kext or a userland ADSP bridge to publish.

Either way, the source must report gravity in the unrotated panel's coordinates: x right, y up, z out of the screen, so that
upright at rotation 0 reads (0, -1, 0). The driver applies the mounting matrix, as Android does. The app checks for a sensor at
start and each time the menu opens. Once a driver appears, the Auto-rotate item becomes available in the menu without rebuilding the app.

To check the sector maths on the host: `cc orient-test.c -lm && ./a.out`.
