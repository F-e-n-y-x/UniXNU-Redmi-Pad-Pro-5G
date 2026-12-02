# Patches, 2026-12-02

Each patch starts with a header (what, why, how it was verified, status). Apply in number order with `patch -p1` in the tree
named in the header: `UniXNU-ruan-macos` (the board dir, `unixnu-ruan-macos/` here is an older snapshot) or `UniXNU-macos`
(the UniXNU checkout, for `drivers/GopFramebuffer`). They are diffs against the 2026-12-01 sources; later trees may need fuzz.

| # | Patch | Status |
|---|---|---|
| 01 | touch double-rotation removal (NativeHidInput.cpp) | verified |
| 02 | GPU zap metadata page -> 0x80D40000 | verified |
| 03-07 | CPU idle set: SPMI lock, xnu timer-bounded WFI, series, USB idle cmds, default boot-args | verified |
| 08 | display: WindowServer rotation, dest-rect accept, touch-rotate ignored, vsync 60 Hz, scaling 1/1 | verified (scaling partial) |
| 09 | GPU PLL + `gpu.clk` (boost off by default) | gpu.clk verified, boost experimental |
| 10 | RuanTune (Ruan Fixes power modes) | verified |
| experimental/ | native touchscreen digitizer, fb-rates refresh menu | untested |
