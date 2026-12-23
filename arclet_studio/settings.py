"""What a game asks of a console and of the server. Kept in game.json, changed here and never by hand."""
import json

import arclet_sdk as sdk
from . import files
from .scenes import check

LEVELS = ("no", "uses", "requires")  # not used, works without it, does not start without it
FEATURES = ("audio", "rumble", "sd", "3d", "net", "local", "match", "cloud-database", "cloud-files")
BUTTONS = ("x", "y", "l1", "r1", "l2", "r2", "start", "select")
PLAYERS = ("player_create", "relay", "wasm")
FIELDS = ("display", "features", "buttons", "hosts", "ram", "ram_wanted", "sessions", "server", "achievements")


def groups(meta):
    return {level: meta.get(level) if isinstance(meta.get(level), dict) else {} for level in ("uses", "requires")}


def read(root):
    meta = sdk.metadata(root)
    level = lambda kind, name: next((g for g in ("requires", "uses") if name in groups(meta)[g].get(kind, [])), "no")
    shown = {"id", "name", "description", "genre", "author", "icon", "cover", "screenshots", "version", "sdk",
             "uses", "requires", "net", *FIELDS}
    return dict(display=meta.get("display", ["mono", "color"]),
                features={name: level("features", name) for name in FEATURES},
                buttons={name: level("buttons", name) for name in BUTTONS},
                hosts=meta.get("net", {}).get("hosts", []), ram=meta.get("ram", 0),
                ram_wanted=meta.get("ram_wanted", meta.get("ram", 0)), sessions=meta.get("sessions"),
                server=meta.get("server"), achievements=meta.get("achievements", []),
                other={k: v for k, v in meta.items() if k not in shown})


def leveled(meta, kind, values, known):
    check(isinstance(values, dict) and values.keys() <= set(known) and all(v in LEVELS for v in values.values()),
          kind, "expected names from " + ", ".join(known) + " with no, uses or requires")
    for name, level in values.items():
        for group in ("uses", "requires"):
            has = groups(meta)[group].get(kind, [])
            if level != group and name in has:
                meta[group] = {**meta[group], kind: [n for n in has if n != name]}
            elif level == group and name not in has:
                # A game that lists nothing still needs the six usual buttons.
                usual = {"buttons": ["core"]} if group == "requires" and group not in meta else {}
                now = {**usual, **groups(meta)[group]}
                meta[group] = {**now, kind: [*now.get(kind, []), name]}


def write(root, values):
    """Change only the given settings; the game keeps the old ones when the SDK refuses them."""
    check(isinstance(values, dict) and values and values.keys() <= set(FIELDS), "settings",
          "expected some of " + ", ".join(FIELDS))
    meta = json.loads((root / "game.json").read_text(encoding="utf-8"))
    for key, value in values.items():
        if key == "features":
            leveled(meta, key, value, FEATURES)
        elif key == "buttons":
            leveled(meta, key, value, BUTTONS)
        elif key == "hosts":
            check(isinstance(value, list) and all(isinstance(v, str) and v.strip() for v in value), key, "expected site names")
            if value:
                meta["net"] = {**meta.get("net", {}), "hosts": [v.strip() for v in value]}
            else:
                meta.pop("net", None)
        elif key == "server":
            check(value is None or isinstance(value, str) and value.startswith("server/") and value.endswith(".cpp")
                  and files.source(root, value).is_file(), key, "expected a C++ file in the server folder")
            meta[key] = value
        elif key == "sessions":
            check(value is None or isinstance(value, dict) and value.keys() == {"max_players", *PLAYERS}, key,
                  "expected max_players, " + ", ".join(PLAYERS))
            meta[key] = value
        else:
            meta[key] = value
        if meta.get(key) in (None, [], 0) and key != "display":
            meta.pop(key, None)
    if rooms := meta.get("sessions"):
        check(bool(rooms["wasm"]) == bool(meta.get("server")), "sessions", "wasm is on exactly when the game has server code")
        check(rooms["wasm"] or rooms["relay"], "sessions", "rooms need relay or server code")
    if "achievements" in values:
        from .achievements import checked
        checked(meta.get("achievements", []))
    files.write(root, "game.json", json.dumps(meta, ensure_ascii=False, indent=2) + "\n")
    return read(root)
