#!/usr/bin/env python3
"""Says whether a BMP picture of the screen is the checkerboard of fake-server.py, pixel for pixel.

    scripts/compare-checkerboard.py PICTURE.bmp NAME [ROWS]

With ROWS only that many rows at the top count: the place of the menu bar.
"""
import struct
import sys

# Where the app says that it has no permission to capture the keys.
STATUS_ROWS = range(40, 84)

data = open(sys.argv[1], "rb").read()
start, = struct.unpack_from("<I", data, 10)
width, height = struct.unpack_from("<ii", data, 18)
bits, = struct.unpack_from("<H", data, 28)
step = bits // 8
stride = (width * step + 3) // 4 * 4
wrong = []
rows = int(sys.argv[3]) if len(sys.argv) > 3 else abs(height)
for y in range(rows):
    if y in STATUS_ROWS:
        continue
    row = start + stride * (height - 1 - y if height > 0 else y)
    for x in range(width):
        pixel = data[row + x * step:row + x * step + 3]
        is_right = min(pixel) > 200 if (x + y) % 2 == 0 else max(pixel) < 55
        if not is_right:
            wrong.append((x, y))
print(f"{sys.argv[2]}: {width}x{rows}, {len(wrong)} wrong pixels", wrong[:3], wrong[-3:])
sys.exit(bool(wrong))
