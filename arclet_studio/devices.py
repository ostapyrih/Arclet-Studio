"""Virtual consoles of the Device Manager. Each keeps its own flash: the OS, games and saves."""
import contextlib
import json
import re
import secrets
import shutil
from typing import NamedTuple

import arclet_sdk as sdk

from . import platform_io


class Hardware(NamedTuple):
    title: str
    display: str
    width: int
    height: int
    boot: int  # what the Studio S3 firmware is told at start
    audio: bool


HARDWARE = {
    "breadboard-mono": Hardware("Breadboard Mono", "mono", 128, 64, 2, False),
    "kodeck-v05": Hardware("Kodeck v0.5", "color", 320, 240, 0, True),
    "h1": Hardware("H1", "color", 320, 240, 1, False),
}
FLASH, EFUSE, CARD = "flash.bin", "flash.efuse", "console.json"


def base():
    return sdk.home() / "studio/devices"


def folder(ident):
    if not isinstance(ident, str) or not re.fullmatch("[0-9a-f]{8}", ident) or not (base() / ident / CARD).is_file():
        raise ValueError("Unknown virtual console")
    return base() / ident


def read(ident):
    data = json.loads((folder(ident) / CARD).read_text("utf-8"))
    if data.get("hardware") not in HARDWARE:
        raise ValueError("This virtual console needs a newer Studio")
    return data


def write(path, data):
    temp = path / ("." + CARD)
    temp.write_text(json.dumps(data, ensure_ascii=False), encoding="utf-8")
    temp.replace(path / CARD)


def title(name):
    if not isinstance(name, str) or not name.strip() or len(name) > 40 or not name.isprintable():
        raise ValueError("Give the console a name of up to 40 characters")
    return name.strip()


@contextlib.contextmanager
def hold(ident):
    """Nobody else runs or changes this console meanwhile, in this Studio or another window."""
    with (folder(ident) / "lock").open("a") as lock:
        try:
            platform_io.lock_flash(lock)
        except BlockingIOError:
            raise ValueError("This virtual console is running") from None
        yield


def running(ident):
    try:
        with hold(ident):
            return False
    except ValueError:
        return True


def booted(ident, version):
    """The console said which OS it runs; it can update itself, so this is asked at every start."""
    data = read(ident)
    if data.get("system") != version:
        write(folder(ident), dict(data, system=version))


def listed():
    rows = []
    for path in base().glob("*/" + CARD):
        ident = path.parent.name
        try:
            data = read(ident)
        except (ValueError, OSError):
            continue
        kind = HARDWARE[data["hardware"]]
        rows.append(dict(id=ident, name=data["name"], hardware=data["hardware"], title=kind.title,
                         display=kind.display, width=kind.width, height=kind.height, audio=kind.audio,
                         running=running(ident), system=data.get("system"), account=data.get("account", "test")))
    return sorted(rows, key=lambda row: (row["name"].casefold(), row["id"]))


def kinds():
    return [dict(id=k, title=v.title, display=v.display, width=v.width, height=v.height, audio=v.audio)
            for k, v in HARDWARE.items()]


def create(hardware, name=None):
    if hardware not in HARDWARE:
        raise ValueError("Unknown console hardware")
    name = title(name or HARDWARE[hardware].title)
    ident = secrets.token_hex(4)
    path = base() / ident
    path.mkdir(parents=True)
    write(path, dict(name=name, hardware=hardware))
    return next(row for row in listed() if row["id"] == ident)


def rename(ident, name):
    write(folder(ident), dict(read(ident), name=title(name)))


def account(ident, value):
    """Who plays in Development: `test` for Player 1 and 2, `own` for the Arclet ID signed in on the console."""
    if value not in ("test", "own"):
        raise ValueError("Expected test or own")
    write(folder(ident), dict(read(ident), account=value))


def reset(ident):
    """Back to a new console: the next start puts the current signed OS on it."""
    with hold(ident):
        for name in (FLASH, EFUSE):
            (folder(ident) / name).unlink(missing_ok=True)
        data = read(ident)
        data.pop("system", None)
        write(folder(ident), data)


def remove(ident):
    path = folder(ident)
    with hold(ident):
        # The card goes first: without it the rest is not a console any more.
        (path / CARD).unlink()
    shutil.rmtree(path)
