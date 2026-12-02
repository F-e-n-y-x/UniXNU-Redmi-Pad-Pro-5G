#!/bin/bash
# shot-land.sh OUT.png: full-resolution screenshot that is correct with fb-rotate=1 (the scanout holds a 1600x2560 portrait copy;
# ruan-usbdbg fullshot reads it with the 2560x1600 landscape size, so re-read the bytes as portrait and turn them back).
set -e; O=${1:?out.png}; U="$(cd "$(dirname "$0")/.." && pwd)/ruan-usbdbg.py"; T=$(mktemp --suffix=.png)
timeout 300 python3 "$U" fullshot -o "$T" >/dev/null
python3 -c "
import sys; from PIL import Image
im=Image.open(sys.argv[1]); w,h=im.size
im=Image.frombytes(im.mode,(h,w),im.tobytes()).rotate(90,expand=True) if w>h else im
im.save(sys.argv[2])" "$T" "$O"; rm -f "$T"; echo "$O"
