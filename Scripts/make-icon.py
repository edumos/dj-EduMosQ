#!/usr/bin/env python3
"""Draws the app icon (1024x1024, opaque PNG) with nothing but the standard library.

Two overlapping records in the deck colours on a dark background.
Usage: Scripts/make-icon.py App/Assets.xcassets/AppIcon.appiconset/icon-1024.png
"""
import math
import struct
import sys
import zlib

SIZE = 1024
DECK_A = (64, 184, 255)
DECK_B = (255, 140, 51)


def mix(a, b, t):
    return tuple(a[i] + (b[i] - a[i]) * t for i in range(3))


def coverage(distance, radius):
    """1 inside a circle of `radius`, 0 outside, with a one-pixel soft edge."""
    return min(max(radius - distance + 0.5, 0.0), 1.0)


def record(color, x, y, cx, cy, radius, pixel):
    d = math.hypot(x - cx, y - cy)
    body = coverage(d, radius)
    if body <= 0:
        return pixel
    # Dark vinyl with fine grooves, a coloured label and a spindle hole.
    groove = 0.5 + 0.5 * math.sin(d * 0.55)
    shade = 26 + 10 * groove * (1 if d > radius * 0.42 else 0)
    vinyl = (shade, shade, shade + 4)
    label = coverage(d, radius * 0.40)
    hole = coverage(d, radius * 0.055)
    rim = coverage(d, radius) - coverage(d, radius - 10)
    out = mix(vinyl, color, label)
    out = mix(out, (12, 12, 14), hole)
    out = mix(out, color, rim * 0.9)
    return mix(pixel, out, body)


def main(path):
    rows = bytearray()
    for y in range(SIZE):
        rows.append(0)  # PNG filter type: none
        for x in range(SIZE):
            t = y / SIZE
            pixel = mix((30, 32, 40), (8, 8, 12), t)
            pixel = record(DECK_A, x, y, 372, 512, 300, pixel)
            pixel = record(DECK_B, x, y, 652, 512, 300, pixel)
            rows.extend(int(round(min(max(c, 0), 255))) for c in pixel)

    def chunk(kind, data):
        body = kind + data
        return struct.pack(">I", len(data)) + body + struct.pack(">I", zlib.crc32(body))

    header = struct.pack(">IIBBBBB", SIZE, SIZE, 8, 2, 0, 0, 0)  # 8-bit RGB, no alpha
    with open(path, "wb") as out:
        out.write(b"\x89PNG\r\n\x1a\n")
        out.write(chunk(b"IHDR", header))
        out.write(chunk(b"IDAT", zlib.compress(bytes(rows), 9)))
        out.write(chunk(b"IEND", b""))


if __name__ == "__main__":
    main(sys.argv[1])
