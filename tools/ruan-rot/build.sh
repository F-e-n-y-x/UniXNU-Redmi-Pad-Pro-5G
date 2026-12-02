#!/bin/sh
# build.sh: cross-compile ruan-rot on the Linux host, like ruan-brightnessd (plain arm64, linked by ld64.lld, which signs
# arm64 ad hoc), then run the project's adhoc-resign.py for the CDHash (ruan-rot.cdhash) that the trust bundle needs.
# The SDK is unpacked once from the CLTools pkg into $SDK_CACHE (/opt/unixnu-linux/CommandLineTools holds only cctools headers).
set -eu
HERE=$(cd "$(dirname "$0")" && pwd)
CLANG=${CLANG:-/opt/unixnu-linux/llvm/bin/clang}
PKG=${SDK_PKG:-./CLTools_macOSNMOS_SDK.pkg}   # Apple Command Line Tools SDK pkg: download it yourself, it is not shipped here
CACHE=${SDK_CACHE:-/tmp/ruan-rot-sdk}
SDK=${SDK:-$CACHE/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk}
if [ ! -d "$SDK/System/Library/Frameworks/CoreGraphics.framework" ]; then
    mkdir -p "$CACHE"
    python3 -I "$HERE/unpack-sdk-pkg.py" "$PKG" | (cd "$CACHE" && cpio -idm --quiet --no-absolute-filenames)
fi
"$CLANG" -target arm64-apple-macos26.0 -isysroot "$SDK" -fuse-ld=lld -O2 -Wall -Wextra -Werror "$HERE/ruan-rot.c" \
    -framework CoreFoundation -framework CoreGraphics -framework IOKit -o "$HERE/ruan-rot"
rm -rf "$HERE/.sign" && mkdir "$HERE/.sign" && mv "$HERE/ruan-rot" "$HERE/.sign/"
python3 "$HERE/../../macos/tools/adhoc-resign.py" "$HERE/.sign" "$HERE/ruan-rot.cdhash"
mv "$HERE/.sign/ruan-rot" "$HERE/ruan-rot" && rmdir "$HERE/.sign"
echo "ruan-rot CDHash $(cat "$HERE/ruan-rot.cdhash")"
