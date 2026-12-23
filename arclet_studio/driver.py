"""The 3D driver of a virtual console: a game in 3D does not start without one.

A person installs it from Store > Drivers. A new virtual console has no games and no drivers, so Studio
brings the signed package of the Store itself. The console checks its signature."""
import hashlib
import json
import os
import re
import time
from urllib.request import urlopen

import arclet_sdk as sdk

from .board import Board
from .platform_io import trust_the_web

STORE = "https://ostapyrih.github.io/Arclet-Store/v1/"
FRESH = 24 * 3600  # seconds the answer of the Store is good for
LIMIT = 1 << 20


def needed(info):
    """Whether a game with these facts (arclet_compat) draws in 3D."""
    return "r3d" in info["interfaces"]


def _read(url):
    with urlopen(url, timeout=20) as reply:
        body = reply.read(LIMIT + 1)
    if len(body) > LIMIT:
        raise ValueError("The Store sent too much")
    return body


def _fetch(folder, chip):
    revision = str(json.loads(_read(STORE + "index.json"))["revision"])
    if not re.fullmatch("[0-9a-f]{64}", revision):
        raise ValueError("unknown catalog")
    rows = [g for g in json.loads(_read(f"{STORE}{revision}/system.json"))["games"]
            if g.get("kind") == "driver" and g["driver"]["provides"] == "render3d" and chip in g["targets"]]
    best = max(rows, key=lambda g: g["driver"]["priority"])
    target = best["targets"][chip]
    if not target["url"].startswith("https://") or not re.fullmatch(r"\d+\.\d+\.\d+", best["version"]):
        raise ValueError("unknown catalog")
    saved = folder / f"{chip}.arc"
    if not saved.is_file() or hashlib.sha512(saved.read_bytes()).hexdigest() != target["sha512"]:
        body = _read(target["url"])
        if hashlib.sha512(body).hexdigest() != target["sha512"]:
            raise ValueError("the driver came damaged")
        part = saved.with_suffix(f".{os.getpid()}")
        part.write_bytes(body)
        part.replace(saved)
    facts = folder / f"{chip}.json"
    part = facts.with_suffix(f".{os.getpid()}")
    part.write_text(json.dumps(dict(id=best["id"], version=best["version"])))
    part.replace(facts)


def package(chip="esp32s3"):
    """(id, version, bytes) of the Store's driver. Without internet the last one is used."""
    folder = sdk.home() / "studio/drivers"
    folder.mkdir(parents=True, exist_ok=True)
    facts, saved = folder / f"{chip}.json", folder / f"{chip}.arc"
    ready = facts.is_file() and saved.is_file()
    if not ready or time.time() - facts.stat().st_mtime > FRESH:
        try:
            trust_the_web()
            _fetch(folder, chip)
        except (OSError, ValueError, KeyError, TypeError) as exc:
            if not ready:
                raise ValueError("The 3D driver of the console could not be downloaded from Arclet Store. "
                                 f"Check the internet and start the game again ({exc})") from None
    row = json.loads(facts.read_text())
    return row["id"], row["version"], saved.read_bytes()


def provide(conn, name, log):
    """Gives the console the driver unless it has this version already."""
    ident, version, body = package()
    board = Board(conn, name)
    if any(row["id"] == "dev." + ident and row["version"] == version for row in board.games()):
        return
    log(f"Installing the 3D driver {version}")
    board.install(body)
