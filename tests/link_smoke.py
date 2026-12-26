"""Local services on consoles with the real system: a match, Database, Files and server code.

`python tests/link_smoke.py [database-demo files-demo runtime-demo queue-demo]`. Needs the emulator, the
device tools and, for runtime-demo, the server tools. No account and no internet are used."""
import os
from pathlib import Path
import shutil
import sys
import tempfile
import threading
import time

from arclet_sdk import sdk_root
from arclet_studio import devices, tools
from arclet_studio.core import Core

A, B = 1 << 4, 1 << 5  # the simulator's and the consoles' button mask
END = "finished", "failed", "cancelled"
GAMES = dict.fromkeys(("database-demo", "files-demo", "runtime-demo")) | {"queue-demo": "breadboard-mono"}


class Run:
    def __init__(self):
        self.events, self.news = [], threading.Condition()
        self.core = Core(self.event)
        self.call = lambda method, **params: self.core.methods()[method](**params)

    def event(self, data):
        with self.news:
            self.events.append(data)
            self.news.notify_all()

    def wait(self, seconds, test, what):
        limit = time.monotonic() + seconds
        with self.news:
            while True:
                for e in self.events:
                    if test(e):
                        return e
                    if e["event"] == "failed":
                        raise AssertionError(f"{what}: {e}")
                if not self.news.wait(limit - time.monotonic()):
                    raise AssertionError(f"{what}: nothing in {seconds} s\n" + "\n".join(map(str, self.events[-25:])))

    def end(self, operation, seconds, what):
        return self.wait(seconds, lambda e: e.get("operation") == operation and e["event"] in END, what)

    def press(self, operation, button, *players):
        for held in (button, 0):
            for player in players:
                self.call("session.input", operation=operation, buttons=held, **({"player": player} if player else {}))
            time.sleep(.15)

    def rows(self, service, **fields):
        rows = self.call("inspector.list", service=service)
        return [r for r in rows if all(r.get(k) == v for k, v in fields.items())]


def exercise(name, folder):
    root = Path(shutil.copytree(sdk_root(os.environ.get("ARCLET_SDK_PIN", "0.2.11")) / "sdk/examples" / name, folder / name))
    run, made = Run(), []
    try:
        made.append(devices.create("breadboard-mono")["id"])
        if GAMES[name]:
            made.append(devices.create(GAMES[name])["id"])
        run.call("project.open", path=str(root))
        built = run.end(run.call("project.build")["operation"], 90, "build")
        assert built["event"] == "finished", built
        start = time.monotonic()
        op = run.call("session.start", target="qemu", device=made[0], **({"pair": made[1]} if made[1:] else {}))["operation"]
        started = run.wait(120, lambda e: e["event"] == "running", "start")
        print(f"{name}: running after {time.monotonic() - start:.0f} s", flush=True)
        began = time.monotonic()
        if name in ("database-demo", "files-demo"):
            service, codes = dict(database=("database", [204, 200, 204, 409, 200, 204, 404]), files=("storage", [404, 204, 200]))[name.split("-")[0]]
            for _ in range(6):  # the first press can come before the game
                run.press(op, A, None)
                time.sleep(1)
                if run.rows(service):
                    break
            limit = time.monotonic() + 25
            while len(run.rows(service)) < len(codes) and time.monotonic() < limit:
                time.sleep(.1)
            got = [r["code"] for r in run.rows(service)]
            assert got == codes, (got, run.events[-20:])
        elif name == "runtime-demo":
            ended = run.end(op, 40, "run")
            assert ended["exitCode"] == 0, (ended, run.rows("runtime"), run.events[-30:])
            rows = run.rows("runtime")
            assert [r["replay"] for r in rows if r["action"] == "rpc"] == [False, True], rows
            assert [r["code"] for r in rows if r["action"] == "transfer"] == [403, 200], rows
        else:
            assert [c["player"] for c in started["clients"]] == [1, 2]
            limit = time.monotonic() + 40
            while len(run.rows("matchmaking", action="relay")) < 2:
                assert time.monotonic() < limit, run.rows("matchmaking")
                if not run.rows("matchmaking", action="matched"):
                    run.press(op, A, 1, 2)
                time.sleep(.5)
        print(f"{name}: passed in {time.monotonic() - began:.1f} s", flush=True)
        if name != "runtime-demo":
            run.call("session.input", operation=op, key="Q")
            run.end(op, 20, "HOME")
    finally:
        run.core.close()
        for ident in made:
            devices.remove(ident)


if __name__ == "__main__":
    tools.environment()
    with tempfile.TemporaryDirectory() as work:
        for game in sys.argv[1:] or GAMES:
            exercise(game, Path(work))
    print("Verified Local services on virtual consoles")
