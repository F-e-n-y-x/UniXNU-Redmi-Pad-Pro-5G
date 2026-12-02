#!/bin/sh
# build.sh: cross-compile Ruan Fixes on the Linux host like ../ruan-rot: one arm64 Mach-O with Info.plist embedded in
# __TEXT,__info_plist (bundle id com.ruan.fixes, LSUIElement), linked by ld64.lld, then macos/tools/adhoc-resign.py for the
# CDHash (ruan-fixes.cdhash) that the trust bundle needs. Runs the host self-test of orient.h first.
set -eu
HERE=$(cd "$(dirname "$0")" && pwd)
CLANG=${CLANG:-/opt/unixnu-linux/llvm/bin/clang}
PKG=${SDK_PKG:-./CLTools_macOSNMOS_SDK.pkg}   # Apple Command Line Tools SDK pkg: download it yourself, it is not shipped here
CACHE=${SDK_CACHE:-/tmp/ruan-rot-sdk}
SDK=${SDK:-$CACHE/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk}
if [ ! -d "$SDK/System/Library/Frameworks/AppKit.framework" ]; then
    mkdir -p "$CACHE"
    python3 -I "$HERE/../ruan-rot/unpack-sdk-pkg.py" "$PKG" | (cd "$CACHE" && cpio -idm --quiet --no-absolute-filenames)
fi
${HOSTCC:-cc} -O2 -Wall -Wextra -Werror "$HERE/orient-test.c" -lm -o "$HERE/.orient-test" && "$HERE/.orient-test" && rm "$HERE/.orient-test"
"$CLANG" -target arm64-apple-macos26.0 -isysroot "$SDK" -fuse-ld=lld -O2 -Wall -Wextra -Werror -fobjc-arc \
    "$HERE/ruan-fixes.m" -Wl,-sectcreate,__TEXT,__info_plist,"$HERE/Info.plist" \
    -framework AppKit -framework Foundation -framework CoreGraphics -framework IOKit -framework CoreFoundation -framework ApplicationServices -lobjc \
    -o "$HERE/ruan-fixes"
rm -rf "$HERE/.sign" && mkdir "$HERE/.sign" && mv "$HERE/ruan-fixes" "$HERE/.sign/"
python3 "$HERE/../../macos/tools/adhoc-resign.py" "$HERE/.sign" "$HERE/ruan-fixes.cdhash"
mv "$HERE/.sign/ruan-fixes" "$HERE/ruan-fixes" && rmdir "$HERE/.sign"
echo "ruan-fixes CDHash $(cat "$HERE/ruan-fixes.cdhash")"
