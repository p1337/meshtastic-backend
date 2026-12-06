#!/usr/bin/env python3
"""Validate the checked-in BikeXercise mark and normalize its PNG to opaque RGB.
No old bicycle rendering, internet or additional package is needed.
"""
import pathlib
import struct
import zlib

icon = pathlib.Path(__file__).resolve().parents[1] / "Sources/Assets.xcassets/AppIcon.appiconset/app-icon-1024.png"
png = icon.read_bytes()
assert png.startswith(b"\x89PNG\r\n\x1a\n"), "Invalid PNG signature"
chunks = []
offset = 8
while offset < len(png):
    length = struct.unpack_from(">I", png, offset)[0]
    tag = png[offset + 4:offset + 8]
    data = png[offset + 8:offset + 8 + length]
    crc = struct.unpack_from(">I", png, offset + 8 + length)[0]
    assert zlib.crc32(tag + data) & 0xffffffff == crc, "PNG CRC mismatch"
    chunks.append((tag, data))
    offset += 12 + length
header = next(data for tag, data in chunks if tag == b"IHDR")
width, height, depth, kind, compression, filtering, interlace = struct.unpack(">IIBBBBB", header)
assert (width, height, depth, compression, filtering, interlace) == (1024, 1024, 8, 0, 0, 0)
assert kind in (2, 3) and not any(tag == b"tRNS" for tag, _ in chunks), "Icon must be opaque"
if kind == 3:
    palette = next(data for tag, data in chunks if tag == b"PLTE")
    rows = zlib.decompress(b"".join(data for tag, data in chunks if tag == b"IDAT"))
    assert len(rows) == height * (width + 1)
    rgb = bytearray()
    for y in range(height):
        row = rows[y * (width + 1):(y + 1) * (width + 1)]
        assert row[0] == 0, "Unexpected filter in the checked-in indexed icon"
        rgb.append(0)
        for index in row[1:]:
            rgb.extend(palette[index * 3:index * 3 + 3])
    def chunk(tag, data):
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data) & 0xffffffff)
    png = (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0))
           + chunk(b"IDAT", zlib.compress(rgb, 9)) + chunk(b"IEND", b""))
    icon.write_bytes(png)
print("BikeXercise app icon validated: opaque RGB, 1024 x 1024")
