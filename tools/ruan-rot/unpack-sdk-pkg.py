#!/usr/bin/env python3
"""unpack-sdk-pkg.py PKG > cpio: write the Payload of a flat macOS .pkg (xar, pbzx or gzip) as a cpio stream to stdout."""
import gzip
import lzma
import re
import struct
import sys
import zlib

f = open(sys.argv[1], 'rb')
magic, hdr, _, toc_z, _, _ = struct.unpack('>4sHHQQI', f.read(28))
assert magic == b'xar!', 'not a xar archive'
f.seek(hdr)
toc = zlib.decompress(f.read(toc_z)).decode()
m = re.search(r'<file[^>]*>(?:(?!</file>).)*?<name>Payload</name>.*?</file>', toc, re.S)
assert m, 'no Payload in the pkg'
off, length = (int(re.search(rf'<data>.*?<{k}>(\d+)</{k}>', m.group(0), re.S).group(1)) for k in ('offset', 'length'))
f.seek(hdr + toc_z + off)
out = sys.stdout.buffer
head = f.read(4)
if head == b'pbzx':
    flags = struct.unpack('>Q', f.read(8))[0]
    while flags & (1 << 24):
        flags, size = struct.unpack('>QQ', f.read(16))
        chunk = f.read(size)
        out.write(lzma.decompress(chunk) if chunk[:6] == b'\xfd7zXZ\x00' else chunk)
else:
    out.write(gzip.decompress(head + f.read(length - 4)))
