"""What a component of a scene object holds: one table for checks, links, the Inspector and agents."""
import base64
from pathlib import Path
import re

BUTTONS = ("a", "b", "left", "right", "up", "down")
ANCHORS = ("top-left", "top", "top-right", "left", "center", "right", "bottom-left", "bottom", "bottom-right")
GRAPHIC = ("sprite", "image")
# Asset types a scene can use by ID.
BOUND = (*GRAPHIC, "sample", "song", "strings")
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


def usual(spec):
    """A field that a file may leave out: it has the value of a new one then."""
    return dict(spec, usual=spec["new"])


# "new" is the value of a component just added. None there means the author chooses first.
COMPONENTS = {
    "Position2D": dict(x=integer(), y=integer()),
    "Sprite": dict(asset=asset(*GRAPHIC), frame=usual(integer(0, 65535, 0)), flip=usual(flag())),
    "Animation": dict(clips=dict(kind="clips", new=[]), flip=usual(flag())),
    "Tiles": dict(asset=asset("sprite"), rows=dict(kind="rows", new=["-1"]), solid=dict(kind="tiles", new=[])),
    "Shape": dict(form=choice("rect", "circle", "line", "line-up"), width=integer(1, 4096, 16), height=integer(1, 4096, 16),
                  fill=flag(True), color=integer(0, 254, 7), mono=integer(0, 254, 7)),
    "Layer": dict(order=integer(-1000, 1000, 0), move_x=integer(0, 100, 100), move_y=integer(0, 100, 100),
                  repeat_x=flag(), repeat_y=flag()),
    "Particles": dict(event=choice("always", "start", "touch", "remove", "press", "script"), count=integer(1, 64, 12),
                      life=integer(10, 10000, 500), speed=integer(0, 1000, 40), direction=integer(0, 359, 90),
                      spread=integer(0, 360, 360), gravity=integer(-2000, 2000, 60), size=integer(1, 16, 1),
                      color=integer(0, 254, 7)),
    "Box": dict(width=integer(1, new=8), height=integer(1, new=8), solid=flag()),
    "Script": dict(source=dict(kind="script", new=None)),
    "Sound": dict(event=choice("start", "touch", "remove", "press"), action=usual(choice("play", "stop")),
                  asset=asset("sample", "song"), volume=usual(integer(0, 15, 12)), pan=usual(integer(-100, 100, 0)),
                  repeat=usual(flag())),
    "Camera": dict(object=link("object")),
    "Exit": dict(target=link("scene"), entry=link("entry", True), object=link("object"),
                 button=choice(*BUTTONS, optional=True)),
    "Entry": dict(object=link("object")),
    "Transition": dict(button=choice(*BUTTONS), target=link("scene")),
    "Screen": dict(anchor=choice(*ANCHORS)),
    "Text": dict(text=dict(kind="text", new="Text"), strings=asset("strings", optional=True),
                 color=integer(0, 254, 7), align=choice("left", "center", "right"), object=link("object", True)),
    "Button": dict(target=link("scene", True), first=flag()),
    "Background": dict(color=integer(0, 254, 0), mono=integer(0, 254, 0)),
    "Fade": dict(style=choice("curtain", "blinds"), time=integer(50, 5000, 300), color=integer(0, 254, 0)),
}
SCENE_ONLY = ("Transition", "Exit", "Camera", "Background", "Fade")
# One in a scene.
SINGLE = ("Camera", "Background", "Fade")
SEVERAL = ("Sound", "Transition", "Particles")
LOOKS = ("Sprite", "Tiles", "Animation", "Shape")
CLIP = dict(name=dict(kind="name"), asset=asset(*GRAPHIC), frames=dict(kind="frames", new=[0]), ms=integer(1, 60000, 100),
            loop=flag(True), when=choice("still", "moving", "rising", "falling", optional=True),
            next=dict(kind="clip", optional=True, new=None), sound=asset("sample", optional=True))
# The types of the values a script asks the author for.
FIELDS = {"int": dict(kind="int", min=-2147483648, max=2147483647, new=0), "bool": flag(),
          "object": link("object", True), "sprite": asset(*GRAPHIC, optional=True),
          "sound": asset("sample", optional=True), "music": asset("song", optional=True), "scene": link("scene", True)}


def font():
    """The built-in font that Text draws with, for a preview in the editor."""
    source = (Path(__file__).parent / "engine/font_data.cpp").read_text(encoding="utf-8")
    codes, bits = ([int(n) for n in re.search(rf"kFontMain_{part}\[\] = \{{([\d,]+)\}}", source)[1].split(",")]
                   for part in ("cp", "bits"))
    width, height, spacing = map(int, re.search(r"kFontMain = \{(\d+), (\d+), (\d+)", source).groups())
    return dict(width=width, height=height, spacing=spacing, codes=codes, bits=base64.b64encode(bytes(bits)).decode("ascii"))


def catalog():
    """For clients: every component with its fields, the types of script fields and the font of texts."""
    return dict(font=font(), components={n: dict(fields=f, scene=n in SCENE_ONLY, single=n in SINGLE, several=n in SEVERAL) for n, f in COMPONENTS.items()},
                clip=CLIP, script=FIELDS)


def need(ok, where, reason):
    if not ok:
        raise ValueError(f"{where}: {reason}")


def check(value, spec, where, ref):
    """Check one value. `ref(kind, target, where, types)` notes a link to be found later."""
    kind = spec["kind"]
    if value is None:
        need(spec.get("optional"), where, {"asset": "choose an asset", "object": "choose an object",
                                           "scene": "choose a scene", "script": "choose a script"}.get(kind, "a value is missing"))
    elif kind == "int":
        need(type(value) is int and spec["min"] <= value <= spec["max"], where,
             f"expected a whole number from {spec['min']} to {spec['max']}")
    elif kind == "bool":
        need(type(value) is bool, where, "expected true or false")
    elif kind == "choice":
        need(value in spec["values"], where, "expected one of " + ", ".join(spec["values"]))
    elif kind in ("asset", "object", "scene", "entry"):
        need(isinstance(value, str), where, "expected an ID")
        ref(kind, value, where, spec.get("types"))
    elif kind == "text":
        need(isinstance(value, str), where, "expected text")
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
    return [(component, k) for k, f in COMPONENTS.get(component["type"], {}).items()
            if f["kind"] == "object" and k in component]


def sheet(file, entry):
    """Frame width, height and count of a sprite, from the header of its PNG."""
    with open(file, "rb") as data:
        head = data.read(24)
    need(head[:8] == b"\x89PNG\r\n\x1a\n" and len(head) == 24, entry["file"], "not a PNG")
    w, h = int.from_bytes(head[16:20], "big"), int.from_bytes(head[20:24], "big")
    fw, fh = entry.get("frame", [w, h])
    return fw, fh, max(1, w // fw) * max(1, h // fh)
