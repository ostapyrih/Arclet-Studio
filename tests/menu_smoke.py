"""How long the menu of a virtual console stands still while the console is on the network.

The checks of Arclet OS run it on every new image: ARCLET_FACTORY is that image. Without it
the released one is measured."""
import os
from pathlib import Path
import sys
import tempfile
import time

from arclet_studio import console, devices, tools

SECONDS, LIMIT = 40, 1.5
LEFT, RIGHT = 4, 8


def measure(hardware):
    kind, log, stops = devices.HARDWARE[hardware], [], []
    ident = devices.create(hardware)["id"]
    try:
        if factory := os.environ.get("ARCLET_FACTORY"):
            image = Path(factory).read_bytes()
            (devices.folder(ident) / devices.FLASH).write_bytes(image + b"\xff" * ((16 << 20) - len(image)))
        with tempfile.TemporaryDirectory() as work:
            media = Path(work) / "media"
            media.write_bytes(bytes(8 + 2 * (8 + kind.width * kind.height * 2 + console.SOUND)))

            def emit(event, **data):
                log.append((time.monotonic(), data.get("text", event)))

            with console.session(dict(device=ident, package=None, media=str(media)), emit) as session:
                shared = session.panel.media
                began = shown = pressed = time.monotonic()
                picture, press = None, 0
                while (now := time.monotonic()) - began < SECONDS:
                    if session.exit_code is not None:
                        raise SystemExit(f"{hardware}: the console stopped")
                    if text := session.poll():
                        emit("log", text=text)
                    if now >= pressed:  # the language cards of a new console move from side to side
                        shared.words[1] = (RIGHT, 0, LEFT, 0)[press % 4]
                        press, pressed = press + 1, now + .15
                    at = 16 + (shared.words[0] & 1) * shared.slot
                    now_shown = bytes(shared.map[at:at + shared.bytes])
                    if now_shown != picture:
                        if picture is not None:
                            stops.append((now - shown, shown - began))
                        picture, shown = now_shown, now
                    time.sleep(.01)
                stops.append((time.monotonic() - shown, shown - began))
    finally:
        devices.remove(ident)
    longest, at = max(stops)
    print(f"{hardware}: {len(stops)} pictures, longest stop {longest:.2f} s at {at:.1f} s", flush=True)
    for stop, start in sorted(stops, reverse=True)[:3]:
        if stop > .5:
            print(f"  {stop:.2f} s from {start:.2f} s")
            for when, text in log:
                if start - 1 < when - began < start + stop + .5:
                    print(f"    {when - began:6.2f} {text[:150]}")
    return longest


if __name__ == "__main__":
    tools.environment()
    slow = [name for name in sys.argv[1:] or devices.HARDWARE if measure(name) > LIMIT]
    if slow:
        sys.exit("The menu stood still on " + ", ".join(slow))
