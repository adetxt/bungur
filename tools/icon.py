#!/usr/bin/env python3
"""Draws assets/icon.png (1024 px): a window with a tab sidebar and a prompt. Run only to change the icon."""
import struct, sys, zlib

N, SS = 1024, 3

def rounded(x, y, x0, y0, x1, y1, r):
    dx = max(x0 + r - x, 0, x - (x1 - r)); dy = max(y0 + r - y, 0, y - (y1 - r))
    return x0 <= x <= x1 and y0 <= y <= y1 and dx * dx + dy * dy <= r * r

def stroke(x, y, ax, ay, bx, by, w):
    vx, vy = bx - ax, by - ay
    t = max(0.0, min(1.0, ((x - ax) * vx + (y - ay) * vy) / (vx * vx + vy * vy)))
    return (x - ax - t * vx) ** 2 + (y - ay - t * vy) ** 2 <= w * w

def color(x, y):
    if not rounded(x, y, 100, 100, 924, 924, 186): return None
    c = (11, 14, 20)
    if x < 366: c = (24, 28, 35)
    if 364 <= x < 368: c = (44, 50, 60)
    for i, tint in enumerate(((230, 180, 80), (70, 78, 92), (70, 78, 92))):
        if rounded(x, y, 156, 262 + i * 104, 312, 318 + i * 104, 28): c = tint
    if stroke(x, y, 470, 392, 590, 512, 27) or stroke(x, y, 590, 512, 470, 632, 27): c = (149, 230, 203)
    if rounded(x, y, 648, 590, 812, 644, 16): c = (230, 180, 80)
    return c

rows = bytearray()
for py in range(N):
    rows.append(0)
    for px in range(N):
        r = g = b = a = 0
        for sy in range(SS):
            for sx in range(SS):
                c = color(px + (sx + .5) / SS, py + (sy + .5) / SS)
                if c: r += c[0]; g += c[1]; b += c[2]; a += 1
        rows += bytes((r // a, g // a, b // a, a * 255 // (SS * SS))) if a else b"\0\0\0\0"

def chunk(kind, data):
    return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))

with open(sys.argv[1], "wb") as f:
    f.write(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", N, N, 8, 6, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(bytes(rows), 9)) + chunk(b"IEND", b""))
