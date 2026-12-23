"""Places of objects in 3D, and models from 3D editors.

A place is (x, y, z, yaw, pitch, roll): units to the right, up and forward, and degrees."""
import math
from pathlib import Path
import re

AXES = ("x", "y", "z", "yaw", "pitch", "roll")
HOME = (0,) * 6


def rotation(yaw, pitch, roll):
    """Rows right, up and forward of a turn: roll, then pitch, then yaw, as on the console."""
    sy, cy, sp, cp, sr, cr = (f(math.radians(a)) for a in (yaw, pitch, roll) for f in (math.sin, math.cos))
    r, u, f = (cy, 0, -sy), (-sy * sp, cp, -cy * sp), (sy * cp, sp, cy * cp)
    return [[a * cr + b * sr for a, b in zip(r, u)], [b * cr - a * sr for a, b in zip(r, u)], list(f)]


def angles(turn):
    """Whole degrees of a rotation."""
    right, _, forward = turn
    pitch = math.asin(max(-1, min(1, forward[1])))
    if abs(forward[1]) > .99999:  # straight up or down: yaw and roll are one turn
        yaw, roll = math.atan2(-right[2], right[0]), 0
    else:
        yaw = math.atan2(forward[0], forward[2])
        flat, over, _ = rotation(math.degrees(yaw), math.degrees(pitch), 0)
        roll = math.atan2(sum(a * b for a, b in zip(right, over)), sum(a * b for a, b in zip(right, flat)))
    return tuple(round(math.degrees(a)) for a in (yaw, pitch, roll))


def nested(outer, place):
    """A place given inside another one, as a place of the world."""
    if outer is None:
        return tuple(place)
    if not any(outer[3:]):
        return tuple(a + b for a, b in zip(outer[:3], place[:3])) + tuple(place[3:])
    m, n = rotation(*outer[3:]), rotation(*place[3:])
    at = (round(o + sum(place[i] * m[i][k] for i in range(3))) for k, o in enumerate(outer[:3]))
    return (*at, *angles([[sum(row[i] * m[i][k] for i in range(3)) for k in range(3)] for row in n]))


def relative(outer, world):
    """A place of the world as one inside `outer`: the other way of nested()."""
    if outer is None:
        return tuple(world)
    way = [a - b for a, b in zip(world[:3], outer[:3])]
    if not any(outer[3:]):
        return (*way, *world[3:])
    m, n = rotation(*outer[3:]), rotation(*world[3:])
    at = (round(sum(a * b for a, b in zip(way, row))) for row in m)
    return (*at, *angles([[sum(a * b for a, b in zip(part, row)) for row in m] for part in n]))


def ready(meta):
    """Whether a game asks the console for 3D."""
    requires = meta.get("requires")
    return isinstance(requires, dict) and "3d" in (requires.get("features") or [])


def enable(meta):
    """The manifest of the same game in 3D: for color displays, with memory for the canvas and the 3D frame."""
    requires = dict(meta.get("requires") or {})
    requires["features"] = [f for f in requires.get("features") or [] if f != "3d"] + ["3d"]
    return dict(meta, display=["color"], requires=requires, ram=max(meta.get("ram") or 0, 118784))


def of(component):
    return tuple(component[k] for k in AXES)


def own(obj):
    return next((c for c in obj["components"] if c["type"] == "Position3D"), None)


def place(objects, obj):
    """Where an object is in its scene with all its parents, or None when it is not in 3D."""
    chain = []
    for _ in objects:
        if spot := own(obj):
            chain.append(of(spot))
        above = obj.get("parent")
        obj = next((o for o in objects if o["id"] == above), None)
        if obj is None:
            break
    result = None
    for spot in reversed(chain):
        result = nested(result, spot)
    return result


# Models from 3D editors

def read(file):
    """The names of the materials of an OBJ file, the size of the model and its MTL files."""
    names, libraries, low, high, faces = [], [], [math.inf] * 3, [-math.inf] * 3, 0
    current = "default"
    for line in Path(file).read_text(encoding="utf-8", errors="replace").splitlines():
        word, _, rest = line.strip().partition(" ")
        if word == "v":
            try:
                point = [float(v) for v in rest.split()[:3]]
            except ValueError:
                continue  # the SDK tells what is wrong with the file
            for i, v in enumerate(point):
                low[i], high[i] = min(low[i], v), max(high[i], v)
        elif word == "usemtl":
            current = rest.strip() or "default"
        elif word == "mtllib":
            libraries.append(rest.strip())
        elif word == "f":
            faces += 1
            if current not in names:
                names.append(current)
    size = max((b - a for a, b in zip(low, high)), default=0) if faces else 0
    return dict(materials=names, libraries=libraries, size=size if math.isfinite(size) else 0)


def fitting(size):
    """How many units one unit of a file is, for a model of about 32 units."""
    return 2 ** max(-10, min(10, round(math.log2(32 / size)))) if size > 0 else 1


def library(file):
    """The colours and pictures that the MTL files beside an OBJ give to its materials."""
    file, found, name = Path(file), {}, None
    for part in read(file)["libraries"]:
        path = file.parent / part
        if not path.resolve().is_relative_to(file.parent.resolve()) or not path.is_file():
            continue
        for line in path.read_text(encoding="utf-8", errors="replace").splitlines():
            word, _, rest = line.strip().partition(" ")
            values = rest.split()
            try:
                if word == "newmtl":
                    name = rest.strip()
                    found[name] = {}
                elif name is None or not values:
                    continue
                elif word == "Kd":
                    color = "".join(f"{round(255 * max(0, min(1, float(v)))):02x}" for v in values[:3])
                    if len(color) == 6 and color != "ffffff":
                        found[name]["color"] = "#" + color
                elif word == "d" and float(values[0]) < 1:
                    found[name]["alpha"] = round(255 * max(0, float(values[0])))
                elif word == "map_Kd":
                    # Options of the map stand before its name.
                    picture = file.parent / re.sub(r"^(-\w+ +(on|off|[-\d. ]+) +)*", "", rest).replace("\\", "/").strip()
                    if picture.suffix.lower() == ".png" and picture.is_file() \
                            and picture.resolve().is_relative_to(file.parent.resolve()):
                        found[name]["texture"] = picture
            except ValueError:
                continue
    return found
