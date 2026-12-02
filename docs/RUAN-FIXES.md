# Ruan Fixes (menu-bar app)

Source: [tools/ruan-fixes/](../tools/ruan-fixes/) (no binaries; build with `build.sh` and an Apple CLTools SDK you download
yourself). Kernel side: [patches/2026-12-02/10-ruan-tune.patch](../patches/2026-12-02/10-ruan-tune.patch).

## Design rule: fallback only
Ruan Fixes only fills gaps where macOS has no working UI on this tablet. When macOS can do something itself (e.g. Low Power
Mode), the app follows the macOS setting instead of replacing it. Menus for features the kernel cannot do yet stay hidden.

## Features and status (2026-12-02)
| Feature | How | Status |
|---|---|---|
| Rotation 0/90/180/270 | `SLSSetDisplayRotation` (the Settings Rotation row is hidden for built-in panels) | verified (k32) |
| Power modes: Balanced / Low Power | RuanTune `{bl-cap-pct, cpu-cap-mhz, idle-us}`; follows macOS Low Power Mode | verified (k33: CPU 1113/1190 MHz, -480 mA) |
| On-screen keyboard | own keyboard window (v2.1), opens on demand / when typing | opens (k34); typing into other apps needs Accessibility, which the Settings pane cannot grant yet |
| Long-press = right-click, screenshot, battery details, restart to fastboot | userland | built, partly tested |
| Safe resolution | picks native-sized modes only | **do not use**: still freezes (see FIXES.md, Open) |
| USB host / touch mouse mode | needs kernel support | hidden |

## Install
`tools/ruan-fixes/make-macos-data.ruan-fixes.patch` adds the app and its LaunchAgent (`com.ruan.fixes.plist`) to the Data
image built by `tools/make-macos-data.py`; the app's CDHash must be added to the trust list like other Data binaries.
