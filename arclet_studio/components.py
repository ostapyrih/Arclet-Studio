"""What a component of a scene object holds: one table for checks, links, the Inspector and agents."""
import base64
from pathlib import Path
import re

BUTTONS = ("a", "b", "left", "right", "up", "down")
ANCHORS = ("top-left", "top", "top-right", "left", "center", "right", "bottom-left", "bottom", "bottom-right")
GRAPHIC = ("sprite", "image")
# Asset types a scene can use by ID.
BOUND = (*GRAPHIC, "sample", "song", "strings", "model")
NAME = re.compile(r"[A-Za-z_][A-Za-z0-9_-]*")


def integer(low=-32768, high=32767, new=0):
    return dict(kind="int", min=low, max=high, new=new)


def flag(new=False):
    return dict(kind="bool", new=new)


def choice(*values, optional=False):
    return dict(kind="choice", values=list(values), optional=optional, new=None if optional else values[0])


def asset(*types, optional=False):
    return dict(kind="asset", types=list(types), optional=optional, new=None)


def link(kind, optional=False):
    return dict(kind=kind, optional=optional, new=None)


def tag():
    return dict(kind="tag", new="")


def usual(spec):
    """A field that a file may leave out: it has the value of a new one then."""
    return dict(spec, usual=spec["new"])


def on(field, spec, *values):
    """A field that means something only while another one has one of these values."""
    return dict(spec, on={field: list(values)})


# What an Event does, with the fields of each action. "who" is this object, the one it touches, or `object` of the scene.
ACTIONS = {
    "spawn": dict(prefab=link("prefab"), x=usual(integer()), y=usual(integer())),
    "remove": {}, "show": {}, "hide": {}, "wake": {}, "sleep": {},
    "enable": dict(component=choice("Sprite", "Animation", "Tiles", "Shape", "Model", "Box", "Box3D", "Body", "Path", "Spin",
                                    "Text", "Button", "Particles", "Event", "Script")),
    "add": dict(value=link("value"), amount=usual(integer(-2147483648, 2147483647, 1))),
    "set": dict(value=link("value"), amount=usual(integer(-2147483648, 2147483647, 1))),
    "play": dict(asset=asset("sample", "song"), volume=usual(integer(0, 15, 12)), pan=usual(integer(-100, 100, 0)),
                 repeat=usual(flag())),
    "stop": dict(asset=asset("sample", "song")),
    "burst": {}, "camera": {}, "call": dict(name=dict(kind="name", new="open")),
}
ACTIONS["disable"] = ACTIONS["enable"]
# These are about the whole game, not about an object.
GLOBAL = ("add", "set", "play", "stop")
WHO = dict(who=usual(choice("self", "other", "object")), object=on("who", usual(link("object", True)), "object"))

# "new" is the value of a component just added. None there means the author chooses first.
COMPONENTS = {
    "Position2D": dict(x=integer(), y=integer()),
    "Sprite": dict(asset=asset(*GRAPHIC), frame=usual(integer(0, 65535, 0)), flip=usual(flag())),
    "Animation": dict(clips=dict(kind="clips", new=[]), flip=usual(flag())),
    "Tiles": dict(asset=asset("sprite"), rows=dict(kind="rows", new=["-1"]), solid=dict(kind="tiles", new=[]),
                  through=usual(dict(kind="tiles", new=[])), moving=usual(dict(kind="moving", new=[])), changes=usual(flag())),
    "Shape": dict(form=choice("rect", "circle", "line", "line-up"), width=integer(1, 4096, 16), height=integer(1, 4096, 16),
                  fill=flag(True), color=integer(0, 254, 7), mono=integer(0, 254, 7)),
    "Layer": dict(order=integer(-1000, 1000, 0), move_x=integer(0, 100, 100), move_y=integer(0, 100, 100),
                  repeat_x=flag(), repeat_y=flag()),
    "Particles": dict(always=flag(True), count=integer(1, 64, 12),
                      life=integer(10, 10000, 500), speed=integer(0, 1000, 40), direction=integer(0, 359, 90),
                      spread=integer(0, 360, 360), gravity=integer(-2000, 2000, 60), size=integer(1, 16, 1),
                      color=integer(0, 254, 7)),
    "Box": dict(width=integer(1, new=8), height=integer(1, new=8), solid=flag(), through=usual(flag()),
                tag=usual(tag()), touches=usual(tag())),
    "Body": dict(speed_x=integer(-2000, 2000, 0), speed_y=integer(-2000, 2000, 0), gravity=integer(-4000, 4000, 600),
                 fall=integer(0, 2000, 240), bounce=integer(0, 100, 0), turn=flag(), ledges=flag(), face=flag(True)),
    "Path": dict(x=integer(new=32), y=integer(), time=integer(50, 60000, 1500), wait=integer(0, 60000, 0),
                 way=choice("back", "loop", "once")),
    "Event": dict(when=choice("start", "touch", "leave", "press", "remove", "button", "every", "after", "number", "outside", "wall"),
                  tag=on("when", usual(tag()), "touch", "leave"),
                  button=on("when", usual(choice(*BUTTONS, optional=True)), "button"),
                  time=on("when", usual(integer(50, 60000, 1000)), "every", "after"),
                  value=usual(link("value", True)), test=usual(choice("at-least", "less", "equal")),
                  amount=usual(integer(-2147483648, 2147483647, 1)), do=dict(kind="actions", new=[])),
    "Script": dict(source=dict(kind="script", new=None)),
    "Camera": dict(object=link("object", True), first=usual(flag()), smooth=usual(integer(0, 2000, 0)), free_x=usual(integer(0, 4096, 0)),
                   free_y=usual(integer(0, 4096, 0))),
    "Screen": dict(anchor=choice(*ANCHORS)),
    "Text": dict(text=dict(kind="text", new="Text"), strings=asset("strings", optional=True),
                 color=integer(0, 254, 7), align=choice("left", "center", "right"), object=link("object", True)),
    "Button": dict(target=link("scene", True), first=flag()),
    "Background": dict(color=integer(0, 254, 0), mono=integer(0, 254, 0)),
    "Fade": dict(style=choice("curtain", "blinds"), time=integer(50, 5000, 300), color=integer(0, 254, 0)),
    "Position3D": dict(x=integer(), y=integer(), z=integer(), yaw=integer(-360, 360, 0), pitch=integer(-360, 360, 0),
                       roll=integer(-360, 360, 0)),
    "Model": dict(asset=asset("model"), scale=integer(1, 10000, 100), shadow=flag(True)),
    "Box3D": dict(width=integer(1, new=16), height=integer(1, new=16), depth=integer(1, new=16), x=integer(), y=integer(),
                  z=integer(), solid=flag(), tag=tag(), touches=tag()),
    "Spin": dict(yaw=integer(-3600, 3600, 90), pitch=integer(-3600, 3600, 0), roll=integer(-3600, 3600, 0)),
    "Camera3D": dict(object=link("object", True), first=usual(flag()), turn=flag(), smooth=integer(0, 2000, 0), horizon=integer(0, 119, 60)),
    "Light3D": dict(yaw=integer(-360, 360, -30), pitch=integer(-90, 90, 45), intensity=integer(0, 255, 192),
                    ambient=integer(0, 255, 64), shadow=choice("none", "floor", "map"), strength=integer(0, 255, 112),
                    floor=integer()),
}
# These can be switched off, here or during the game.
for _name in ACTIONS["enable"]["component"]["values"]:
    if _name not in ("Particles", "Event"):
        COMPONENTS[_name]["enabled"] = usual(flag(True))
SCENE_ONLY = ("Camera", "Background", "Fade", "Camera3D", "Light3D")
# One in a scene.
SINGLE = ("Background", "Fade", "Light3D")
CAMERAS = ("Camera", "Camera3D")
# Work only on an object that is in 3D: it or a parent has a Position3D.
SPACE = ("Position3D", "Model", "Box3D", "Spin", "Camera3D")
# Draw or move on the flat screen, so an object in 3D cannot have them.
FLAT = ("Position2D", "Sprite", "Animation", "Tiles", "Shape", "Layer", "Particles", "Box", "Body", "Path", "Camera",
        "Screen", "Text", "Button")
SEVERAL = ("Script", "Particles", "Event")
LOOKS = ("Sprite", "Tiles", "Animation", "Shape")
CLIP = dict(name=dict(kind="name"), asset=asset(*GRAPHIC), frames=dict(kind="frames", new=[0]), ms=integer(1, 60000, 100),
            loop=flag(True), when=choice("still", "moving", "rising", "falling", optional=True),
            next=dict(kind="clip", optional=True, new=None), sound=asset("sample", optional=True))
# A tile that shows `count` pictures of the sprite from its own one on.
MOVING = dict(tile=integer(0, 254, 0), count=integer(2, 254, 2), ms=integer(20, 60000, 200))
# The types of the values a script asks the author for.
FIELDS = {"int": dict(kind="int", min=-2147483648, max=2147483647, new=0), "bool": flag(),
          "object": link("object", True), "sprite": asset(*GRAPHIC, optional=True),
          "sound": asset("sample", optional=True), "music": asset("song", optional=True), "scene": link("scene", True), "prefab": link("prefab", True),
          "spot": link("spot", True)}


# Components that are gone, and what does their work now. Shown where a scene still has one.
GONE = {
    "Transition": "a Button opens a scene by itself; for a key use a Script with world.go",
    "Exit": "use a Box and a Script that calls world.go when it is touched",
    "Entry": "delete it: the script that opens the scene names the object to appear at",
    "Life": "use an Event with the action remove",
    "Count": "use an Event with the action add or set",
    "Condition": "use an Event for a number, or the number inside another Event",
    "Spawner": "use an Event with the action spawn",
    "Sound": "use an Event with the action play",
}


def unfit(c):
    """Why this Studio does not know a component of a file, else None. The scene opens all the same."""
    name = c["type"]
    if name not in COMPONENTS:
        return f"unknown component {name}: " + GONE.get(name, "delete it or use another one")
    known = COMPONENTS[name]
    extra = c.keys() - known.keys() - {"id", "type"} - ({"values"} if name == "Script" else set())
    missing = {k for k, f in known.items() if "usual" not in f} - c.keys()
    if extra or missing:
        lists = [", ".join(sorted(names)) or "-" for names in (extra, missing)]
        return f"{name} has other fields now: delete it and add it again. Unknown: {lists[0]}. Missing: {lists[1]}"


def font():
    """The built-in font that Text draws with, for a preview in the editor."""
    source = (Path(__file__).parent / "engine/font_data.cpp").read_text(encoding="utf-8")
    codes, bits = ([int(n) for n in re.search(rf"kFontMain_{part}\[\] = \{{([\d,]+)\}}", source)[1].split(",")]
                   for part in ("cp", "bits"))
    width, height, spacing = map(int, re.search(r"kFontMain = \{(\d+), (\d+), (\d+)", source).groups())
    return dict(width=width, height=height, spacing=spacing, codes=codes, bits=base64.b64encode(bytes(bits)).decode("ascii"))


def catalog():
    """For clients: every component with its fields, the types of script fields and the font of texts."""
    return dict(font=font(), components={n: dict(fields=f, scene=n in SCENE_ONLY, single=n in SINGLE, several=n in SEVERAL,
                                                    space=n in SPACE, flat=n in FLAT) for n, f in COMPONENTS.items()},
                clip=CLIP, moving=MOVING, script=FIELDS, actions=ACTIONS, who=WHO, whole=list(GLOBAL))


def need(ok, where, reason):
    if not ok:
        raise ValueError(f"{where}: {reason}")


def check(value, spec, where, ref):
    """Check one value. `ref(kind, target, where, types)` notes a link to be found later."""
    kind = spec["kind"]
    if value is None:
        need(spec.get("optional"), where, {"asset": "choose an asset", "object": "choose an object",
                                           "scene": "choose a scene", "script": "choose a script", "spot": "choose an object",
                                           "prefab": "choose a prefab", "value": "choose a number of the game"}.get(kind, "a value is missing"))
    elif kind == "int":
        need(type(value) is int and spec["min"] <= value <= spec["max"], where,
             f"expected a whole number from {spec['min']} to {spec['max']}")
    elif kind == "bool":
        need(type(value) is bool, where, "expected true or false")
    elif kind == "choice":
        need(value in spec["values"], where, "expected one of " + ", ".join(spec["values"]))
    elif kind in ("asset", "object", "scene", "spot", "prefab", "value"):
        need(isinstance(value, str), where, "expected an ID")
        ref(kind, value, where, spec.get("types"))
    elif kind == "text":
        need(isinstance(value, str), where, "expected text")
    elif kind == "tag":
        need(isinstance(value, str) and (not value or NAME.fullmatch(value)), where, "use Latin letters, digits, _ and -")
    elif kind == "actions":
        need(isinstance(value, list) and len(value) <= 32, where, "expected a list of up to 32 actions")
        for i, act in enumerate(value):
            at = f"{where}/{i}"
            need(isinstance(act, dict) and act.get("do") in ACTIONS, at, "expected do: one of " + ", ".join(ACTIONS))
            known = {**ACTIONS[act["do"]], **({} if act["do"] in GLOBAL else WHO)}
            extra = act.keys() - known.keys() - {"do"}
            need(not extra, at, f"{act['do']} has no {', '.join(sorted(extra))}")
            for key, field in known.items():
                if key in act or "usual" not in field:
                    check(act.get(key), field, f"{at}/{key}", ref)
            need(act.get("who") != "object" or act.get("object") is not None, f"{at}/object", "choose an object")
    elif kind == "moving":
        need(isinstance(value, list) and len(value) <= 64 and all(isinstance(m, dict) and m.keys() == MOVING.keys() for m in value),
             where, "expected a list of " + ", ".join(MOVING))
        for i, item in enumerate(value):
            for key, field in MOVING.items():
                check(item[key], field, f"{where}/{i}/{key}", ref)
        need(len({m["tile"] for m in value}) == len(value), where, "a tile moves in one way")
    elif kind == "name":
        need(isinstance(value, str) and NAME.fullmatch(value), where, "use Latin letters, digits, _ and -")
    elif kind == "rows":
        need(isinstance(value, list) and all(isinstance(r, str) for r in value), where, "expected rows of tile numbers")
        cells(value, where)
    elif kind == "tiles":
        need(isinstance(value, list) and all(type(n) is int and 0 <= n <= 254 for n in value)
             and len(set(value)) == len(value), where, "expected tile numbers from 0 to 254")
    elif kind == "frames":
        need(isinstance(value, list) and 0 < len(value) <= 1000 and all(type(n) is int and 0 <= n <= 65535 for n in value),
             where, "expected frame numbers")
    elif kind == "clips":
        need(isinstance(value, list) and 0 < len(value) <= 100 and all(isinstance(c, dict) for c in value),
             where, "add a clip")
        names = [c.get("name") for c in value]
        for i, clip in enumerate(value):
            at = f"{where}/{i}"
            need(clip.keys() == CLIP.keys(), at, "expected " + ", ".join(CLIP))
            for key, field in CLIP.items():
                check(clip[key], field, f"{at}/{key}", ref)
            need(names.count(clip["name"]) == 1, at + "/name", f"two clips are called {clip['name']}")
            need(clip["next"] is None or clip["next"] in names, at + "/next", f"no clip {clip['next']}")


def cells(rows, where="rows"):
    """Tile numbers of a layer by rows, all of one length; -1 is empty."""
    try:
        data = [[int(v) for v in row.split(",")] if row else [] for row in rows]
    except ValueError:
        raise ValueError(f"{where}: expected numbers with commas") from None
    cols = max(map(len, data), default=0)
    need(cols and len(data) <= 4096 and cols <= 4096, where, "a layer has 1 to 4096 columns and rows")
    need(all(-1 <= v <= 254 for row in data for v in row), where, "tile numbers are -1 to 254")
    return [row + [-1] * (cols - len(row)) for row in data]


def text(data):
    """Rows as they are saved: without empty rows and cells at the end."""
    data = [list(row) for row in data]
    while len(data) > 1 and all(v < 0 for v in data[-1]):
        data.pop()
    cols = max(1, max((i + 1 for row in data for i, v in enumerate(row) if v >= 0), default=1))
    return [",".join(map(str, row[:cols])) for row in data]


def links(component, script=None):
    """The places in a component that name an object of the same scene: (holder, key)."""
    if component["type"] == "Script":
        values = component.get("values", {})
        return [(values, k) for k, t in (script or {}).items() if t == "object" and k in values]
    found = [(component, k) for k, f in COMPONENTS.get(component["type"], {}).items() if f["kind"] == "object" and k in component]
    return found + [(act, "object") for act in actions(component) if act.get("object") is not None]


def actions(component):
    """What an Event does; also of a changed one in an instance."""
    acts = component.get("do") if component["type"] == "Event" else None
    return [act for act in acts if isinstance(act, dict)] if isinstance(acts, list) else []


def sheet(file, entry):
    """Frame width, height and count of a sprite, from the header of its PNG."""
    with open(file, "rb") as data:
        head = data.read(24)
    need(head[:8] == b"\x89PNG\r\n\x1a\n" and len(head) == 24, entry["file"], "not a PNG")
    w, h = int.from_bytes(head[16:20], "big"), int.from_bytes(head[20:24], "big")
    fw, fh = entry.get("frame", [w, h])
    return fw, fh, max(1, w // fw) * max(1, h // fh)
