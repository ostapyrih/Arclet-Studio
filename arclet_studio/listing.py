"""The Store page of a game. It lives in game.json and its pictures in store/, like any source."""
import base64
import json
from pathlib import Path

import arclet_sdk as sdk
from . import files
from .scenes import check

GENRES = ("action", "adventure", "arcade", "puzzle", "platformer", "rpg", "racing", "simulation", "sports", "strategy", "other")
LIMITS = dict(name=dict(en=31, uk=47), description=dict(en=4000, uk=4000))  # bytes
IMAGE_LIMIT = 1 << 20
SCREENS = 6


def read(root):
    meta = sdk.metadata(root)
    result = dict(game=sdk.game_id(meta.get("id")), version=str(meta.get("version", "")), genres=list(GENRES),
                  genre=meta.get("genre"), author=meta.get("author") or "")
    for field in LIMITS:
        value = meta.get(field) or {}
        value = {"en": value} if isinstance(value, str) else value
        result[field] = {lang: value.get(lang) or "" for lang in ("en", "uk")}
    for slot in ("icon", "cover"):
        result[slot] = meta.get(slot) or None
    result["screenshots"] = list(meta.get("screenshots") or [])
    # What the server asks for before a review. Two equal pictures count as one.
    shots = {(root / path).read_bytes() for path in result["screenshots"] if (root / path).is_file()}
    result["missing"] = [name for name, absent in (
        ("name", not any(result["name"].values())), ("genre", not result["genre"]), ("screenshots", len(shots) < 2),
        ("icon", not result["icon"])) if absent]
    return result


def write(root, values):
    """Change only the given fields of game.json."""
    check(isinstance(values, dict) and values, "values", "expected fields of the Store page")
    meta = json.loads((root / "game.json").read_text(encoding="utf-8"))
    for key, value in values.items():
        if key in LIMITS:
            check(isinstance(value, dict) and value.keys() <= LIMITS[key].keys(), key, "expected en and uk texts")
            for lang, text in value.items():
                check(isinstance(text, str) and "\0" not in text and len(text.encode()) <= LIMITS[key][lang],
                      f"{key}.{lang}", f"longer than {LIMITS[key][lang]} bytes")
            old = meta.get(key) or {}
            texts = {**({"en": old} if isinstance(old, str) else old), **{k: v.strip() for k, v in value.items()}}
            value = {k: v for k, v in texts.items() if v}
        elif key == "genre":
            check(value is None or value in GENRES, key, "expected one of " + ", ".join(GENRES))
        elif key in ("icon", "cover"):
            check(value is None or picture(root, value), key, "expected a picture of the game")
        elif key == "screenshots":
            check(isinstance(value, list) and len(value) <= SCREENS and all(picture(root, v) for v in value),
                  key, f"expected up to {SCREENS} pictures of the game")
        elif key in ("version", "author"):
            check(isinstance(value, str), key, "expected a text")
        else:
            check(False, str(key), "not a field of the Store page")
        if value or key in ("version", "author"):
            meta[key] = value
        else:
            meta.pop(key, None)
    files.write(root, "game.json", json.dumps(meta, ensure_ascii=False, indent=2) + "\n")
    return read(root)


def picture(root, path):
    return isinstance(path, str) and files.source(root, path).is_file()


def suffix(data):
    return ".png" if data.startswith(b"\x89PNG\r\n\x1a\n") else ".jpg" if data.startswith(b"\xff\xd8\xff") else None


def add(root, slot, data):
    """Copy a picture into store/ and put it on the page."""
    check(slot in ("icon", "cover", "screenshot"), "slot", "expected icon, cover or screenshot")
    check(len(data) <= IMAGE_LIMIT, slot, "larger than 1 MiB")
    kind = suffix(data)
    check(kind, slot, "expected a PNG or JPEG picture")
    folder = root / "store"
    check(not folder.is_symlink(), "store", "expected a folder")
    page = read(root)
    check(slot != "screenshot" or len(page["screenshots"]) < SCREENS, slot, f"the page already has {SCREENS} screenshots")
    folder.mkdir(exist_ok=True)
    number = 0
    while True:  # never over another picture of the author
        number += 1
        path = f"store/{slot}{number if slot == 'screenshot' or number > 1 else ''}{kind}"
        if not (root / path).exists() or slot != "screenshot" and path == page[slot]:
            break
    files.write(root, path, data=base64.b64encode(data).decode("ascii"))
    return write(root, {"screenshots": [*page["screenshots"], path]} if slot == "screenshot" else {slot: path})


def image(root, slot, source):
    check(isinstance(source, str), "source", "expected a file")
    file = Path(source)
    check(file.is_file(), "source", "no such file")
    check(file.stat().st_size <= IMAGE_LIMIT, slot, "larger than 1 MiB")
    return add(root, slot, file.read_bytes())
