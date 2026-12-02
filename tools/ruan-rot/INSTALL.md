# ruan-rot: install

WindowServer-side rotation (SLSSetDisplayRotation), so the scanout stays portrait and fb-rotate's CPU copy is not needed.
Design: `macOS/.planning/research/fable-2026-12-02/rotation.md`. Nothing here has run on the tablet yet.

## Build

    ./build.sh        # -> ruan-rot (arm64, ad-hoc signed) and ruan-rot.cdhash

Uses /opt/unixnu-linux/llvm/bin/clang, ld64.lld and `macos/tools/adhoc-resign.py`. The SDK is unpacked once from
$SDK_PKG (Apple CLTools_macOSNMOS_SDK.pkg) into /tmp/ruan-rot-sdk (802 MB; `SDK_CACHE=` moves it).

## Into the Data image

1. Apply the hook (from the repo root): `git apply macOS/staged/ruan-rot/make-macos-data.ruan-rot.patch`
2. Build Data with `RUAN_ROT=1` (`RUAN_ROT_DIR=` if the files are elsewhere).

The hook sits in `make-macos-data.py` right after the ruan-brightnessd block and does the same thing: it writes
`/private/var/ngpu/bin/ruan-rot` and `/Library/LaunchAgents/com.ruan.rot.plist`. The existing `adhoc-resign.py` call over
`private/var/ngpu/bin` then signs it and adds its CDHash to `OUT_DIR/oslog.cdhash`, which already goes into the trust bundle.
The CDHash there must equal `ruan-rot.cdhash`.

## Touch (kernel)

`NativeLegacyDisplay.ruan-touch-rotate.patch` (for UniXNU-macos, `git apply` there; not applied, not compiled): adds
`setProperties` with the key `ruan-touch-rotate` (0-3), which sets `native_legacy_rotate`. No userland setter existed: the only
writers were boot-arg fb-rotate, `setRotateLive` (USB `rotate`, requestProbe), and both also start the CPU rotation.
Without the patch ruan-rot still rotates the picture and logs that the touch property was refused.
RuanTouch handles 1 (90) and 3 (270) only; 2 (180) leaves touch unrotated.

## Use

Boot with `fb-rotate=0`.

    ruan-rot info                    # display, rotation, the io_service Settings checks, IOFBProbeOptions, safe mode
    ruan-rot 90                      # or 0, 180, 270; prints the return code, reads back, then sets the touch rotation
    ruan-rot touch 3                 # touch only, if 90 came out mirrored (then 1 and 3 are swapped for this panel)
    echo 90 > /Users/Shared/ruan-rot # the LaunchAgent applies it within 2 s and deletes the file

The LaunchAgent runs `ruan-rot watch-file /Users/Shared/ruan-rot`, which prints `info` first (one program, no shell needed).
Log: `/var/log/ruan-rot.log` as root, `~/Library/Logs/ruan-rot.log` as the user (the LaunchAgent case).
