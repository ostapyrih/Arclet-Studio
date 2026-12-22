"""Every virtual console on this system: the signed OS starts, takes a game, shows it and leaves it.

`python tests/device_smoke.py [HARDWARE ...]` needs the emulator, or --install to get it."""
import argparse
from pathlib import Path
import tempfile
import time

from arclet_studio import devices, tools
from arclet_studio.console import SAMPLES, session

GAME = Path(__file__).with_name("fixtures") / "beacon-step.arc"  # beacon-step of SDK 0.2.5, unsigned


def exercise(hardware, media):
    kind, lines, start = devices.HARDWARE[hardware], [], time.monotonic()

    def emit(event, **data):
        lines.append(f"{time.monotonic() - start:6.1f} {data.get('text', event)}")

    media.write_bytes(bytes(8 + 2 * (8 + kind.width * kind.height * 2 + SAMPLES * 2)))
    ident = devices.create(hardware)["id"]
    print(f"{hardware}: starting", flush=True)
    try:
        for run in ("new", "again"):
            start = time.monotonic()
            with session(dict(device=ident, package=str(GAME), media=str(media)), emit) as game:
                panel, launched = game.panel, time.monotonic() - start
                costs, command = [], panel.command

                def timed(name, **arguments):
                    began = time.monotonic()
                    command(name, **arguments)
                    costs.append(time.monotonic() - began)

                panel.command = timed
                first, began = panel.media.sequence, time.monotonic()
                pictures = set()
                while time.monotonic() - began < 5:
                    game.poll()
                    pictures.add(hash(bytes(panel.media.map[16:16 + panel.media.bytes])))
                shown = panel.media.sequence - first
                asked = time.monotonic()
                game.send_input(b"Q")
                while game.exit_code is None and time.monotonic() - asked < 20:
                    if text := game.poll():
                        emit("log", text=text)
                left = time.monotonic() - asked
                assert panel.failure is None, panel.failure
                assert game.exit_code is not None, "HOME did not leave the game"
                costs.sort()
                print(f"{hardware} {run}: launched in {launched:.1f} s, {len(costs) / 5:.0f} looks and {shown / 5:.0f} "
                      f"pictures a second, a look takes {costs[len(costs) // 2] * 1000:.1f} ms (longest {costs[-1] * 1000:.0f}), "
                      f"HOME took {left:.1f} s", flush=True)
                assert launched < 60 and shown and len(costs) > 50
    except BaseException:
        print(f"{hardware} failed after {time.monotonic() - start:.1f} s", *lines[-40:], sep="\n  ", flush=True)
        raise
    finally:
        devices.remove(ident)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("hardware", nargs="*", default=list(devices.HARDWARE))
    parser.add_argument("--install", action="store_true")
    args = parser.parse_args()
    if args.install:
        tools.install("emulator")
    tools.environment()
    failed = []
    with tempfile.TemporaryDirectory() as work:
        for hardware in args.hardware:
            try:
                exercise(hardware, Path(work) / "media")
            except Exception as exc:
                failed.append(f"{hardware}: {type(exc).__name__}: {exc}")
    if failed:
        raise SystemExit("\n".join(failed))
    print("Verified virtual consoles: " + ", ".join(args.hardware))


if __name__ == "__main__":
    main()
