"""The picture a simulated game shows, as PNG."""
import struct
import sys
import time
import zlib

from .console import SOUND


def png(width, height, pixels, scale):
    """RGB rows as PNG, enlarged so small pixels stay readable."""
    rows = bytearray()
    for y in range(height):
        row = pixels[y * width * 3:(y + 1) * width * 3]
        wide = b"".join(row[x:x + 3] * scale for x in range(0, len(row), 3)) if scale > 1 else row
        rows += (b"\0" + wide) * scale

    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
    head = struct.pack(">IIBBBBB", width * scale, height * scale, 8, 2, 0, 0, 0)
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", head) + chunk(b"IDAT", zlib.compress(bytes(rows), 6)) + chunk(b"IEND", b"")


def rgb(pixel):
    return bytes(((pixel >> 11) * 255 // 31, (pixel >> 5 & 63) * 255 // 63, (pixel & 31) * 255 // 31))


def frame(path, width, height):
    """The picture the game shows now, from the shared memory of the simulator."""
    size = 8 + width * height * 2 + SOUND
    for _ in range(200):
        with open(path, "rb") as file:
            data = file.read()
            sequence = int.from_bytes(data[:4], sys.byteorder)
            start = 8 + (sequence & 1) * size + 8
            file.seek(0)
            if sequence and file.read(4) == data[:4]:
                break
        time.sleep(.01)
    else:
        raise ValueError("The game has not shown a picture yet")
    pixels = struct.unpack_from(f"={width * height}H", data, start)
    colours = {p: rgb(p) for p in set(pixels)}
    return b"".join(colours[p] for p in pixels)
