#!/usr/bin/env python3
"""Generate the 192x192 TitanTune launcher icon (pure stdlib PNG)."""
import os
import struct
import zlib

W = H = 192
OUT = os.path.join(os.path.dirname(__file__), "res", "mipmap", "ic_launcher.png")

def rounded(x, y, x0, y0, x1, y1, r):
    if x < x0 or x >= x1 or y < y0 or y >= y1:
        return False
    cx = min(max(x, x0 + r), x1 - r - 1)
    cy = min(max(y, y0 + r), y1 - r - 1)
    dx = x - cx
    dy = y - cy
    return dx * dx + dy * dy <= r * r

rows = []
for y in range(H):
    row = bytearray([0])
    for x in range(W):
        r = g = b = a = 0
        if rounded(x, y, 4, 4, W - 4, H - 4, 40):
            # dark gradient background
            t = (x + y) / float(W + H)
            r = int(14 + 10 * t)
            g = int(18 + 12 * t)
            b = int(24 + 16 * t)
            a = 255
            # amber "T" glyph
            in_bar = (44 <= x < 148 and 50 <= y < 74)
            in_stem = (86 <= x < 106 and 50 <= y < 146)
            if in_bar or in_stem:
                ty = (y - 50) / 96.0
                r = 255
                g = int(183 - 55 * max(0.0, min(1.0, ty)))
                b = int(77 - 30 * max(0.0, min(1.0, ty)))
            # thin accent underline
            if 56 <= x < 136 and 158 <= y < 164:
                r, g, b = 255, 138, 61
        row += bytes((r, g, b, a))
    rows.append(bytes(row))

raw = b"".join(rows)

def chunk(tag, data):
    c = struct.pack(">I", len(data)) + tag + data
    return c + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)

png = b"\x89PNG\r\n\x1a\n"
png += chunk(b"IHDR", struct.pack(">IIBBBBB", W, H, 8, 6, 0, 0, 0))
png += chunk(b"IDAT", zlib.compress(raw, 9))
png += chunk(b"IEND", b"")
os.makedirs(os.path.dirname(OUT), exist_ok=True)
with open(OUT, "wb") as f:
    f.write(png)
print("wrote", OUT, len(png), "bytes")
