"""Boot a board into its temporary developer console, profile frames or save a PNG."""
import argparse
from functools import lru_cache
import shutil
import struct
import subprocess
import sys
import time
import zlib
from pathlib import Path



class BoardError(ValueError):
    """Why a console on USB cannot be used, with a fixed code for the window."""
    TEXT = dict(
        mode_off="Developer mode is off on this console. Turn it on there: Settings > About, five presses of A on the system version.",
        silent="The console does not answer. Check the cable, the port and that no other program uses it.",
        old_system="This console needs Arclet OS 0.2.23 or newer: Settings > System update.",
        refused="The console refused it")

    def __init__(self, code, detail=""):
        super().__init__(self.TEXT[code] + (f": {detail}" if detail else ""))
        self.code = code


def boot(conn):
    conn.rts = True
    time.sleep(0.12)
    conn.reset_input_buffer()
    conn.rts = False
    deadline = time.monotonic() + 5
    asked = 0
    while time.monotonic() < deadline:
        if time.monotonic() - asked >= .1:
            conn.write(b"--arclet-dev\n")
            asked = time.monotonic()
        line = conn.readline()
        if b"[dev] off" in line:
            raise BoardError("mode_off")
        if b"[dev] ready" in line:
            return
    raise BoardError("silent")


def message(conn, prefix, deadline):
    while time.monotonic() < deadline:
        line = conn.readline()
        if prefix in line:
            return line.split(prefix, 1)[1].strip()
    raise ValueError("Console timed out. Enable the boot flag and keep the launcher or game running.")


def png(width, height, fmt, data):
    mono = fmt == b"mono-pages"
    if len(data) != (width * ((height + 7) // 8) if mono else width * height * 2):
        raise ValueError("Incomplete screenshot")
    rows = bytearray()
    for y in range(height):
        rows.append(0)  # no PNG row filter
        for x in range(width):
            if mono:
                rows.append(255 if data[(y // 8) * width + x] & (1 << (y % 8)) else 0)
            else:
                i = 2 * (y * width + x)
                rgb = data[i] << 8 | data[i + 1]
                rows.extend(((rgb >> 11) * 255 // 31, (rgb >> 5 & 63) * 255 // 63, (rgb & 31) * 255 // 31))

    def chunk(tag, body):
        return struct.pack(">I", len(body)) + tag + body + struct.pack(">I", zlib.crc32(tag + body))

    header = struct.pack(">IIBBBBB", width, height, 8, 0 if mono else 2, 0, 0, 0)
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", header) + chunk(b"IDAT", zlib.compress(rows)) + chunk(b"IEND", b"")


def screenshot(conn, cmd, path):
    conn.write(cmd + b"S")
    deadline = time.monotonic() + 90
    w, h, fmt = message(conn, b"[shot] begin ", deadline).split()
    if fmt not in (b"mono-pages", b"rgb565-be"):
        raise ValueError("Unknown screenshot format")
    w, h = int(w), int(h)
    if not (0 < w <= 1024 and 0 < h <= 1024):
        raise ValueError("Invalid screenshot dimensions")
    data = bytearray()
    while len(data) <= w * h * 2:
        line = message(conn, b"[shot] ", deadline)
        if line == b"end":
            path.write_bytes(png(w, h, fmt, data))
            return
        data.extend(bytes.fromhex(line.decode("ascii")))
    raise ValueError("Screenshot larger than announced")


def symbolizer(elf, parser):
    tool = "xtensa-esp-elf-addr2line"
    binary = shutil.which(tool) or Path.home() / ".platformio/packages/toolchain-xtensa-esp-elf/bin" / tool
    if not elf.is_file() or not Path(binary).is_file():
        parser.error("--elf needs the matching firmware ELF and the PlatformIO Xtensa toolchain")

    @lru_cache(maxsize=512)
    def resolve(address):
        if not address.startswith("0x"):
            return address
        result = subprocess.run([binary, "-f", "-C", "-e", elf, address], capture_output=True, text=True)
        lines = result.stdout.splitlines()
        return f"{lines[0]} ({lines[1]})" if len(lines) == 2 and lines[0] != "??" else address
    return resolve


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--port", required=True)
    p.add_argument("--env", required=True, help="PlatformIO board name, e.g. heltec-v3")
    p.add_argument("--boot", action="store_true", help="Reset the board and send the developer boot flag")
    actions = p.add_mutually_exclusive_group()
    actions.add_argument("--screenshot", type=Path, metavar="FILE.png")
    actions.add_argument("--profile", choices=("on", "off", "live"), help="Enable, disable, or stream until Ctrl-C")
    p.add_argument("--elf", type=Path, help="Resolve native allocation call sites in live mode using this firmware ELF")
    args = p.parse_args()
    if not args.boot and args.profile is None and not args.screenshot:
        p.error("Specify --boot, --profile or --screenshot")
    if args.elf and args.profile != "live":
        p.error("--elf requires --profile live")
    resolve = symbolizer(args.elf, p) if args.elf else None
    cmd = b"arc:" if args.env == "heltec-v3" else b""
    try:
        import serial
    except ImportError:
        p.error("Install arclet-studio-core[usb] for USB support.")
    with serial.Serial(port=None, baudrate=115200, timeout=0.15, write_timeout=2) as conn:
        conn.port = args.port
        conn.dtr = conn.rts = False
        conn.open()
        if args.boot:
            boot(conn)
            print("Developer console enabled until reset.")
        if args.screenshot:
            screenshot(conn, cmd, args.screenshot)
            print(args.screenshot)
        if args.profile is not None:
            enabled = args.profile != "off"
            conn.write(cmd + (b"P" if enabled else b"O"))
            deadline = time.monotonic() + 15
            while True:
                line = message(conn, b"[profile] ", deadline)
                print(line.decode("ascii"))
                if line == (b"started" if enabled else b"stopped"):
                    break
            if args.profile == "live":
                try:
                    while True:
                        line = conn.readline()
                        if line.startswith(b"[profile] "):
                            text = line.decode("utf-8", "replace").rstrip()
                            print(text, flush=True)
                            if resolve and " native_alloc " in text and " pc=" in text:
                                pcs = text.split(" pc=", 1)[1].split(",")
                                print("  " + " <- ".join(resolve(pc) for pc in pcs), flush=True)
                except KeyboardInterrupt:
                    conn.write(cmd + b"O")
                    deadline = time.monotonic() + 15
                    while message(conn, b"[profile] ", deadline) != b"stopped":
                        pass


if __name__ == "__main__":
    try:
        main()
    except (ValueError, OSError) as e:
        sys.exit(str(e))
