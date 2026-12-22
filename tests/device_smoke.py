"""Every virtual console on this system: the signed OS starts, takes a game, shows it and leaves it.

`python tests/device_smoke.py [HARDWARE ...]` needs the emulator, or --install to get it."""
import argparse
import faulthandler
from pathlib import Path
import tempfile
import threading
import time
from unittest import mock

from arclet_studio import console, devices, tools
from arclet_studio.console import SAMPLES, session, studio_reply
from arclet_studio.platform_io import trust_the_web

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
                # The game starts when the network has let go of the radio. Arclet OS before 0.2.22 loses HOME until then.
                text = ""
                while not text.startswith("[loader] '"):
                    assert time.monotonic() - start < 60, "the game was not loaded"
                    if text := game.poll():
                        emit("log", text=text)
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


def browse(hardware, media):
    """At the home screen every press of a button is seen soon, also while the console reads the Store."""
    kind = devices.HARDWARE[hardware]
    media.write_bytes(bytes(8 + 2 * (8 + kind.width * kind.height * 2 + SAMPLES * 2)))
    ident = devices.create(hardware)["id"]
    try:
        with session(dict(device=ident, media=str(media)), lambda *_, **__: None) as console:
            panel, waits, lines, slow = console.panel, [], [], []

            def picture():
                slot = 8 + (panel.media.sequence & 1) * panel.media.slot
                return bytes(panel.media.map[slot + 8:slot + 8 + panel.media.bytes])

            done = threading.Event()

            def follow():
                while not done.is_set():
                    if text := console.poll():
                        lines.append((time.monotonic(), text))

            def seen(bit):
                """Seconds until the screen answers a press, or None."""
                before, asked = picture(), time.monotonic()
                panel.media.words[1] = 1 << bit
                time.sleep(.05)
                panel.media.words[1] = 0
                while picture() == before:
                    if time.monotonic() - asked > 5:
                        return None
                    time.sleep(.002)
                return time.monotonic() - asked

            reader = threading.Thread(target=follow)
            reader.start()
            try:
                time.sleep(4)
                for number in range(40):  # right and left, so that no press meets the end of the menu
                    asked = time.monotonic()
                    waits.append(seen(3 - number % 2) or 5)
                    if waits[-1] > .5:
                        slow.append((asked, waits[-1]))
                    time.sleep(.6)
            finally:
                done.set()
                reader.join()
            assert panel.failure is None, panel.failure
            waits.sort()
            assert waits[20] < .5, waits
            print(f"{hardware} home: a press is seen in {waits[20] * 1000:.0f} ms, the slowest in {waits[-1] * 1000:.0f}", flush=True)
            for asked, wait in slow:
                print(f"  {wait:.1f} s without an answer:", *(f"{at - asked:6.2f} {text}" for at, text in lines
                                                               if -.5 < at - asked < wait + .5), sep="\n    ", flush=True)
    finally:
        devices.remove(ident)


def silent(hardware, media):
    """A console that does not start is started once more, on the same flash and with a new screen."""
    kind, log, waits = devices.HARDWARE[hardware], [], []
    media.write_bytes(bytes(8 + 2 * (8 + kind.width * kind.height * 2 + SAMPLES * 2)))
    ident = devices.create(hardware)["id"]

    def reply(conn, proc, timeout, *args):
        waits.append(timeout)
        if len(waits) == 1:
            raise console.NoReply()
        return studio_reply(conn, proc, timeout, *args)

    try:
        with mock.patch.object(console, "studio_reply", reply), \
                session(dict(device=ident, package=str(GAME), media=str(media)), lambda _, **data: log.append(data.get("text"))) as game:
            assert waits == [30, 90] and "The console did not start. Starting it again" in log, (waits, log)
            game.send_input(b"Q")
            deadline = time.monotonic() + 40
            while game.exit_code is None and time.monotonic() < deadline:
                game.poll()
            assert game.panel.failure is None, game.panel.failure
        print(f"{hardware}: started again after a silent start", flush=True)
    finally:
        devices.remove(ident)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("hardware", nargs="*", default=list(devices.HARDWARE))
    parser.add_argument("--install", action="store_true")
    args = parser.parse_args()
    trust_the_web()
    if args.install:
        tools.install("emulator")
    tools.environment()
    failed = []
    with tempfile.TemporaryDirectory() as work:
        for hardware in args.hardware:
            for check in (exercise, browse) + (silent,) * (hardware == args.hardware[0]):
                faulthandler.dump_traceback_later(150, exit=True)
                try:
                    check(hardware, Path(work) / check.__name__)
                except Exception as exc:
                    failed.append(f"{hardware} {check.__name__}: {type(exc).__name__}: {exc}")
    faulthandler.cancel_dump_traceback_later()
    if failed:
        raise SystemExit("\n".join(failed))
    print("Verified virtual consoles: " + ", ".join(args.hardware))


if __name__ == "__main__":
    main()
