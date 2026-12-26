#!/usr/bin/env python3
"""Draws the app icon (1024x1024, opaque PNG) with nothing but the standard library.

Two rings of light, one per deck in the app's cyan and magenta, crossing
over a waveform, on the app's dark background.
Usage: Scripts/make-icon.py App/Assets.xcassets/AppIcon.appiconset/icon-1024.png
"""
import math
import struct
import sys
import zlib

SIZE = 1024
BACKGROUND = (5, 7, 13)
PANEL = (12, 26, 40)
CYAN = (34, 227, 255)
MAGENTA = (255, 61, 212)
ICE = (220, 230, 255)
# Heights of the waveform's bars, as a fraction of the tallest.
BARS = [0.16, 0.34, 0.24, 0.56, 0.82, 1.0, 0.7, 0.9, 0.5, 0.3, 0.42, 0.18]


def add(pixel, color, amount):
    """Light adds up, as on a screen."""
    return tuple(pixel[i] + color[i] * amount for i in range(3))


def ring(pixel, color, x, y, cx, cy, radius, width, glow):
    d = abs(math.hypot(x - cx, y - cy) - radius)
    core = min(max(width / 2 - d + 0.5, 0.0), 1.0)
    halo = math.exp(-max(d - width / 2, 0.0) / glow) * 0.55
    pixel = add(pixel, color, halo)
    # The tube itself is almost white in the middle, like neon.
    hot = tuple(color[i] + (255 - color[i]) * 0.55 * max(1 - d / (width / 2), 0.0) for i in range(3))
    return tuple(pixel[i] + (hot[i] - pixel[i]) * core for i in range(3)) if core > 0 else pixel


def bars(pixel, x, y):
    count, width, gap, tallest = len(BARS), 22, 14, 330
    left = SIZE / 2 - (count * width + (count - 1) * gap) / 2
    for index, height in enumerate(BARS):
        cx = left + index * (width + gap) + width / 2
        half = tallest * height / 2
        # A bar with round ends: distance to a vertical segment.
        dy = max(abs(y - SIZE / 2) - (half - width / 2), 0.0)
        d = math.hypot(x - cx, dy)
        core = min(max(width / 2 - d + 0.5, 0.0), 1.0)
        if d < 60:
            pixel = add(pixel, ICE, math.exp(-max(d - width / 2, 0.0) / 9) * 0.22)
        if core > 0:
            pixel = tuple(pixel[i] + (ICE[i] - pixel[i]) * core for i in range(3))
    return pixel


def main(path):
    rows = bytearray()
    for y in range(SIZE):
        rows.append(0)  # PNG filter type: none
        for x in range(SIZE):
            # A little light in the middle of the dark.
            t = min(math.hypot(x - SIZE / 2, y - SIZE / 2) / (SIZE * 0.62), 1.0)
            pixel = tuple(PANEL[i] + (BACKGROUND[i] - PANEL[i]) * t for i in range(3))
            pixel = ring(pixel, CYAN, x, y, 400, 512, 286, 30, 26)
            pixel = ring(pixel, MAGENTA, x, y, 624, 512, 286, 30, 26)
            pixel = bars(pixel, x, y)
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
