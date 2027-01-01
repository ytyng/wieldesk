#!/usr/bin/env python3
"""Counts the pixels that differ between two BMP pictures of the screen, in some rows at the bottom.

    scripts/compare-pictures.py A.bmp B.bmp ROWS
"""
import struct
import sys


def bottom_rows(path, rows):
    data = open(path, "rb").read()
    start, = struct.unpack_from("<I", data, 10)
    width, height = struct.unpack_from("<ii", data, 18)
    step = struct.unpack_from("<H", data, 28)[0] // 8
    stride = (width * step + 3) // 4 * 4
    for y in range(rows):
        row = start + stride * (y if height > 0 else -height - 1 - y)
        for x in range(width):
            yield data[row + x * step:row + x * step + 3]


first, second = (bottom_rows(path, int(sys.argv[3])) for path in sys.argv[1:3])
print(sum(max(abs(a - b) for a, b in zip(*pixels)) > 24 for pixels in zip(first, second)))
