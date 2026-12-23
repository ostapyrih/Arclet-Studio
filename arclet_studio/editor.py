"""One local editor per open project. No writes to game files until save."""
from copy import deepcopy
from functools import wraps
import difflib
import hashlib
import json
import os
from pathlib import Path
import re
import tempfile
from uuid import uuid4

import arclet_sdk as sdk
from . import components, platform_io, scenes, space
from .scenes import check


def encode(data):
    return json.dumps(data, ensure_ascii=False, indent=2, allow_nan=False) + "\n"


def atomic(path, text):
    path.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as out:
        temp = Path(out.name)
        try:
            out.write(text.encode())
            out.flush()
            os.fsync(out.fileno())
        except BaseException:
            out.close()
            temp.unlink(missing_ok=True)
            raise
    try:
        if path.exists():
            temp.chmod(path.stat().st_mode & 0o777)
        temp.replace(path)
    finally:
        temp.unlink(missing_ok=True)


def entries(files):
    for path, doc in files.items():
        if path.endswith((".scene.json", ".prefab.json")):
            yield doc, None
            for obj in doc["objects"]:
                yield obj, doc["objects"]
                for c in obj["components"]:
                    yield c, obj["components"]


def find(files, ident):
    for item, siblings in entries(files):
        if item["id"] == ident:
            return item, siblings
    raise ValueError(f"Unknown scene item {ident}")


def family(objects, obj):
    """An object and everything under it, in drawing order."""
    ids, size = {obj["id"]}, 0
    while size != len(ids):
        size = len(ids)
        ids.update(o["id"] for o in objects if o.get("parent") in ids)
    return [o for o in objects if o["id"] in ids]


def registry(files):
    """The fields of every script by its source."""
    return {source: spec["fields"] for source, spec in
            files["studio.json"]["runtime"].get("scripts", {}).items()}


def linked(files, obj):
    """The places in an object that name objects of its scene: (holder, key)."""
    known = registry(files)
    for c in obj["components"]:
        yield from components.links(c, known.get(c.get("source")))
    for ident, values in obj.get("overrides", {}).items():
        source = find(files, ident)[0]
        whole = dict(source, values=values) if source["type"] == "Script" else dict(values, type=source["type"])
        for holder, key in components.links(whole, known.get(source.get("source"))):
            yield (values if holder is whole else holder), key


def clone(files, objects):
    """Copies with fresh IDs. Links among the copies follow them."""
    copies = deepcopy(objects)
    fresh = {o["id"]: "id_" + uuid4().hex for o in copies}
    for obj in copies:
        obj["id"] = fresh[obj["id"]]
        if obj.get("parent") in fresh:
            obj["parent"] = fresh[obj["parent"]]
        for c in obj["components"]:
            c["id"] = "id_" + uuid4().hex
        for holder, key in linked(files, obj):
            if holder[key] in fresh:
                holder[key] = fresh[holder[key]]
    return copies


def extract(files, siblings, obj, ident, name):
    """Make an object with its children a prefab; an instance of it takes its place."""
    path = f"prefabs/{ident}.prefab.json"
    check(path.casefold() not in {p.casefold() for p in files}, path, "already exists")
    check(any(siblings is d.get("objects") for p, d in files.items() if p.endswith(".scene.json")),
          obj["id"], "only an object of a scene can become a prefab")
    block = family(siblings, obj)
    inside = {o["id"] for o in block}
    known = registry(files)
    for item in block:
        for c in item["components"]:
            check(c["type"] not in components.SCENE_ONLY, c["id"], f"{c['type']} belongs to a scene, not to a prefab")
    copies = clone(files, block)
    copies.insert(0, copies.pop(block.index(obj)))  # the first object is the one an instance stands for
    root, overrides = copies[0], {}
    root.pop("parent", None)
    root.pop("visible", None)
    copied = {o["id"] for o in copies}
    for item in copies:
        for c in item["components"]:
            for holder, key in components.links(c, known.get(c.get("source"))):
                if holder[key] is not None and holder[key] not in copied:
                    check(c["type"] != "Event", item["id"], f"an Event acts on {holder[key]}, which would be outside the prefab")
                    # A link out of the prefab belongs to this instance.
                    overrides.setdefault(c["id"], {})[key] = holder[key]
                    holder[key] = None
        for key in [k for values in item.get("overrides", {}).values() for k in values.values()]:
            check(not (isinstance(key, str) and key in {o["id"] for o in siblings} - inside), item["id"],
                  "an instance inside links to an object outside")
    # Links from outside reach the instance; they cannot reach what is inside it.
    for item in siblings:
        if item["id"] not in inside:
            for holder, key in linked(files, item):
                check(holder[key] == obj["id"] or holder[key] not in inside, item["id"],
                      f"links to {holder[key]}, which would be inside the prefab")
    places = ("Position2D", "Position3D")
    position = [c for c in obj["components"] if c["type"] in places]
    root["components"] = [c for c in root["components"] if c["type"] not in places]
    files[path] = dict(schema=1, id=ident, name=name, objects=copies)
    obj["components"] = position
    obj["prefab"] = ident
    obj.pop("overrides", None)
    if overrides:
        obj["overrides"] = overrides
    siblings[:] = [o for o in siblings if o is obj or o["id"] not in inside]


def unpack(files, siblings, item):
    """Make an instance an ordinary object with everything its prefab has. It stays where it is."""
    ident = item.pop("prefab")
    source = next(d for p, d in files.items() if p.endswith(".prefab.json") and d["id"] == ident)
    overrides, copies = item.pop("overrides", {}), deepcopy(source["objects"])
    for c in (c for o in copies for c in o["components"]):
        (c["values"] if c["type"] == "Script" else c).update(overrides.get(c["id"], {}))
    root, *rest = clone(files, copies)
    inside = [root, *rest]
    for obj in inside:
        if obj.get("parent") == root["id"]:
            obj["parent"] = item["id"]
        for holder, key in linked(files, obj):
            if holder[key] == root["id"]:
                holder[key] = item["id"]
    own = {c["type"]: c for c in item["components"]}
    children = [o for o in siblings if o.get("parent") == item["id"]]
    for spot in [c for c in root["components"] if c["type"] in ("Position2D", "Position3D")]:
        # The prefab has a place of its own. Only what came with it is moved by that.
        root["components"].remove(spot)
        flat = spot["type"] == "Position2D"
        if not (any(spot[k] for k in ("x", "y")) if flat else space.of(spot) != space.HOME):
            if spot["type"] not in own:
                item["components"].insert(0, spot)
            continue
        check(flat or not children, item["id"], "objects under it would move with the place its prefab has")
        for child in children:
            at = next((c for c in child["components"] if c["type"] == "Position2D"), None)
            if at is None:
                at = dict(id="id_" + uuid4().hex, type="Position2D", x=0, y=0)
                child["components"].insert(0, at)
            at.update(x=at["x"] - spot["x"], y=at["y"] - spot["y"])
        mine = own.get(spot["type"])
        if mine is None:
            item["components"].insert(0, spot)
        elif flat:
            mine.update(x=mine["x"] + spot["x"], y=mine["y"] + spot["y"])
        else:
            mine.update(zip(space.AXES, space.nested(space.of(mine), space.of(spot))))
    item["components"] += root["components"]
    if not root.get("visible", True):
        item["visible"] = False
    if "prefab" in root:  # a prefab made of another one
        item["prefab"] = root["prefab"]
        if "overrides" in root:
            item["overrides"] = root["overrides"]
    at = next(i for i, o in enumerate(siblings) if o is item) + 1
    siblings[at:at] = rest


def instance(item, ident):
    check(isinstance(item, dict) and "prefab" in item, ident, "not an instance of a prefab")
    return item


def reset(item, component, field=None):
    """Drop the changes an instance has, all of them or of one component or field."""
    overrides = item.get("overrides", {})
    for ident in [component] if component else list(overrides):
        if field:
            overrides.get(ident, {}).pop(field, None)
        if not field or not overrides.get(ident):
            overrides.pop(ident, None)
    if not overrides:
        item.pop("overrides", None)


def paint(files, root, siblings_of, component, cells):
    """Put tiles in a layer; it grows to any side, and stays where it is on the screen."""
    check(isinstance(cells, list) and 0 < len(cells) <= 65536
          and all(isinstance(c, list) and len(c) == 3 and all(type(n) is int for n in c) for c in cells),
          component["id"], "expected cells as [column, row, tile]")
    data = components.cells(component["rows"])
    left = max(0, -min(c for c, _, t in cells if t >= 0)) if any(t >= 0 for *_, t in cells) else 0
    top = max(0, -min(r for _, r, t in cells if t >= 0)) if any(t >= 0 for *_, t in cells) else 0
    reach = [(c + left, r + top, t) for c, r, t in cells if t >= 0 or c + left >= 0 and r + top >= 0]
    data = [[-1] * left + row for row in data]
    data = [[-1] * len(data[0]) for _ in range(top)] + data
    cols = max(len(data[0]), max((c + 1 for c, _, t in reach if t >= 0), default=0))
    rows = max(len(data), max((r + 1 for _, r, t in reach if t >= 0), default=0))
    check(cols <= 4096 and rows <= 4096, component["id"], "a layer has at most 4096 columns and rows")
    data = [row + [-1] * (cols - len(row)) for row in data] + [[-1] * cols for _ in range(rows - len(data))]
    for c, r, t in reach:
        if c < cols and r < rows:
            data[r][c] = t
    component["rows"] = components.text(data)
    if left or top:
        name = files["studio.json"]["assets"].get(component["asset"])
        entry = next((e for e in files.get("assets.json", []) if e["name"] == name), None)
        check(entry is not None, component["id"], "missing asset")
        w, h, _ = components.sheet(root / entry["file"], entry)
        spot = next((c for c in siblings_of if c["type"] == "Position2D"), None)
        if spot is None:
            spot = dict(id="id_" + uuid4().hex, type="Position2D", x=0, y=0)
            siblings_of.insert(0, spot)
        spot["x"] -= left * w
        spot["y"] -= top * h


def place(objects, obj):
    """Where an object is in its scene, with all its parents."""
    x = y = 0
    for _ in objects:
        for c in obj["components"]:
            if c["type"] == "Position2D":
                x, y = x + c["x"], y + c["y"]
        above = obj.get("parent")
        obj = next((o for o in objects if o["id"] == above), None)
        if obj is None:
            break
    return x, y


def move(objects, obj, op):
    """Put an object with its children under a parent, before or after another
    object, without moving it on the screen."""
    block = family(objects, obj)
    parent, near = op.get("parent"), op.get("before") or op.get("after")
    ids = {o["id"]: o for o in objects}
    for key in (parent, near):
        check(key is None or key in ids, obj["id"], f"missing object {key}")
        check(key not in {o["id"] for o in block}, obj["id"], "cannot move into itself")
    x, y = place(objects, obj)
    world, spot = space.place(objects, obj), space.own(obj)
    obj.pop("parent", None)
    if parent:
        obj["parent"] = parent
    if world is not None:
        around = space.place(objects, ids[parent]) if parent else None
        local = space.relative(around, world)
        if spot is not None:
            spot.update(zip(space.AXES, local))
        elif local != space.HOME:
            obj["components"].insert(0, dict(id="id_" + uuid4().hex, type="Position3D", **dict(zip(space.AXES, local))))
    now = place(objects, obj)
    if now != (x, y):
        spot = next((c for c in obj["components"] if c["type"] == "Position2D"), None)
        if spot is None:
            spot = dict(id="id_" + uuid4().hex, type="Position2D", x=0, y=0)
            obj["components"].insert(0, spot)
        spot["x"] += x - now[0]
        spot["y"] += y - now[1]
    rest = [o for o in objects if o not in block]
    if op.get("before"):
        at = rest.index(ids[near])
    else:
        last = ids[near] if near else ids[parent] if parent else None
        at = rest.index(family(rest, last)[-1]) + 1 if last else len(rest)
    objects[:] = rest[:at] + block + rest[at:]


def complete(files, value):
    """A new object or component with the IDs and the usual values it was sent without."""
    if not isinstance(value, dict):
        return value
    value.setdefault("id", "id_" + uuid4().hex)
    if "type" not in value:
        value.setdefault("name", "Object")
        value["components"] = [complete(files, c) for c in value.get("components", [])]
    elif value["type"] in components.COMPONENTS:
        for key, spec in components.COMPONENTS[value["type"]].items():
            if value.get(key) is None:
                value[key] = deepcopy(spec["new"])
        if value["type"] == "Animation" and isinstance(value["clips"], list):
            value["clips"] = [{**{k: deepcopy(s.get("new")) for k, s in components.CLIP.items()}, **c}
                              if isinstance(c, dict) else c for c in value["clips"]]
        if value["type"] == "Script":
            known = registry(files).get(value["source"], {})
            value["values"] = {**{k: components.FIELDS.get(t, {}).get("new") for k, t in known.items()},
                               **value.get("values", {})}
    return value


def game_number(files, name, spec, renamed=None):
    """Add, change, rename or remove a number of the game, with everything that uses it."""
    runtime = files["studio.json"]["runtime"]
    values = runtime.setdefault("values", {})
    places = []
    for item, _ in entries(files):
        fields = components.COMPONENTS.get(item.get("type"), {})
        places += [(item, k) for k, f in fields.items() if f["kind"] == "value" and item.get(k) == name]
        places += [(act, "value") for act in components.actions(item) if act.get("value") == name] if "type" in item else []
        for ident, changed in item.get("overrides", {}).items():
            fields = components.COMPONENTS.get(find(files, ident)[0]["type"], {})
            places += [(changed, k) for k in changed if fields.get(k, {}).get("kind") == "value" and changed[k] == name]
            places += [(act, "value") for act in changed.get("do", ()) if isinstance(act, dict) and act.get("value") == name]
    if spec is None:
        check(name in values, name, "the game has no such number")
        check(not places, name, "objects of the game use this number")
        del values[name]
    elif renamed and renamed != name:
        check(name in values, name, "the game has no such number")
        check(renamed not in values, renamed, "the game already has this number")
        runtime["values"] = {renamed if k == name else k: spec if k == name else v for k, v in values.items()}
        for holder, key in places:
            holder[key] = renamed
        for item, _ in entries(files):
            texts = [item] if item.get("type") == "Text" else list(item.get("overrides", {}).values())
            for holder in texts:
                if isinstance(holder.get("text"), str) and not holder.get("strings"):
                    holder["text"] = holder["text"].replace("{" + name + "}", "{" + renamed + "}")
    else:
        values[name] = spec
    if not runtime["values"]:
        del runtime["values"]


def change(files, op, root=None):
    action = op["op"]
    ident = op["id"]
    check(isinstance(ident, str) and scenes.ID.fullmatch(ident), "id", "invalid ID")
    if action == "create":
        path = f"{op.get('folder', 'scenes')}/{ident}.scene.json"
        check(path.casefold() not in {p.casefold() for p in files}, path, "already exists")
        files[path] = dict(schema=1, id=ident, name=op["name"], objects=[])
    elif action == "import":
        entry = op["asset"]
        bindings = files["studio.json"]["assets"]
        check(ident not in bindings, ident, "already bound")
        check(re.fullmatch(r"[a-zA-Z_][a-zA-Z0-9_]*", entry["name"]), "assets.json/name", "expected SDK symbol")
        bindings[ident] = entry["name"]
        files.setdefault("assets.json", []).append(entry)
    elif action == "assets":
        bindings = files["studio.json"]["assets"]
        name, renamed = op.get("name"), op.get("renamed")
        drawn = {e["name"] for e in op["entries"] if e["type"] in components.BOUND}
        bound = next((i for i, n in bindings.items() if n == name), None) if name else None
        if bound is not None and renamed in drawn:
            bindings[bound] = renamed
        elif bound is not None:
            del bindings[bound]
        for new in [e["name"] for e in op["entries"] if e["name"] in drawn and e["name"] not in bindings.values()]:
            taken = set(bindings) | {i["id"] for i, _ in entries(files)}
            number, free = 2, new + "_art"
            while free in taken:
                free, number = f"{new}_art_{number}", number + 1
            bindings[free] = new
        files["assets.json"] = op["entries"]
    elif action == "register":
        registry = files["studio.json"]["runtime"].setdefault("scripts", {})
        check(op["source"] not in registry, "studio.json/runtime/scripts", "already registered")
        registry[op["source"]] = dict(type=ident, fields=op["fields"])
    elif action == "fields":
        registry = files["studio.json"]["runtime"].get("scripts", {})
        source = op["source"]
        check(source in registry, "studio.json/runtime/scripts", "unknown script")
        before, now = registry[source]["fields"], op["fields"]
        check(isinstance(now, dict), "fields", "expected a field map")
        registry[source]["fields"] = now
        # Objects keep the values that still fit.
        for doc, siblings in list(entries(files)):
            for c in doc["components"] if siblings is not None and "components" in doc else ():
                if c["type"] == "Script" and c["source"] == source:
                    old = c.get("values", {})
                    c["values"] = {k: old[k] if k in old and before.get(k) == t
                                   else components.FIELDS.get(t, {}).get("new") for k, t in now.items()}
                    for item, _ in entries(files):
                        for changed in [item["overrides"].get(c["id"], {})] if "overrides" in item else ():
                            for key in [k for k in changed if now.get(k) != before.get(k)]:
                                del changed[key]
                            if not changed:
                                reset(item, c["id"])
    elif action == "value":
        game_number(files, ident, op["value"], op.get("renamed"))
        return op.get("renamed") or ident
    elif action == "start":
        files["studio.json"]["start"] = ident
    else:
        item, siblings = find(files, ident)
        if action == "field" and item.get("type") == "Script":
            key = op["field"]
            check(key in item.get("values", {}), ident, "unknown script field")
            item["values"][key] = op["value"]
        elif action == "set":
            key = op["field"]
            check(key not in ("id", "type", "schema", "objects", "components")
                  and (key in item or key in ("prefab", "parent", "visible")
                       or key in components.COMPONENTS.get(item.get("type"), ())), ident, "invalid field")
            if key in ("prefab", "parent") and op["value"] is None:
                item.pop(key, None)
            else:
                item[key] = op["value"]
        elif action == "add":
            item["objects" if "objects" in item else "components"].append(complete(files, op["value"]))
            return op["value"]["id"]
        elif action == "remove" and siblings is not None:
            gone = family(siblings, item) if "components" in item else [item]
            siblings[:] = [o for o in siblings if o not in gone]
            if "type" in item:  # instances have nothing to change in it any more
                for other, _ in list(entries(files)):
                    if ident in other.get("overrides", {}):
                        reset(other, ident)
        elif action == "move" and "components" in item:
            move(siblings, item, op)
        elif action == "paint" and item.get("type") == "Tiles":
            paint(files, root, siblings, item, op["cells"])
        elif action == "prefab" and "components" in item:
            extract(files, siblings, item, op["prefab"], op.get("name") or item["name"])
            return op["prefab"]
        elif action == "override":
            source, _ = find(files, op["component"])
            instance(item, ident).setdefault("overrides", {}).setdefault(op["component"], {})[op["field"]] = op["value"]
            kept = source.get("values", {}) if source["type"] == "Script" else source
            if op["field"] in kept and kept[op["field"]] == op["value"]:
                reset(item, op["component"], op["field"])
        elif action == "unpack":
            unpack(files, siblings, instance(item, ident))
        elif action == "reset":
            reset(instance(item, ident), op.get("component"), op.get("field"))
        elif action == "promote":
            # The prefab takes what this instance changed, and with it every instance without its own value.
            overrides = instance(item, ident).get("overrides", {})
            for component in [op["component"]] if op.get("component") else list(overrides):
                source, _ = find(files, component)
                values = overrides.get(component, {})
                for key in [op["field"]] if op.get("field") else list(values):
                    check(key in values, ident, f"{key} is not changed here")
                    links = any(holder is values and k == key or key == "do" and any(holder is act for act in values[key])
                                for holder, k in linked(files, item))
                    check(not links or values[key] is None, ident, f"{key} links to an object of this scene")
                    (source["values"] if source["type"] == "Script" else source)[key] = values[key]
                    reset(item, component, key)
        elif action in ("copy", "duplicate") and "components" in item:
            # "ids" are more objects of the same scene: links among all of them follow the copies.
            chosen = [item]
            for other in op.get("ids", ()):
                found = next((o for o in siblings if o["id"] == other), None)
                check(found is not None, ident, f"missing object {other}")
                if found not in chosen:
                    chosen.append(found)
            inside = {o["id"] for one in chosen for o in family(siblings, one)}
            block = [o for o in siblings if o["id"] in inside]
            copies = clone(files, block)
            new = copies[block.index(item)]
            if action == "copy":
                destination, _ = find(files, op["scene"])
                here = {o["id"] for o in [*destination["objects"], *copies]}
                for obj in copies:
                    if obj.get("parent") not in here:
                        obj.pop("parent", None)
                    for holder, key in linked(files, obj):
                        if holder[key] not in here:  # an object of the other scene
                            holder[key] = None
                destination["objects"].extend(copies)
            else:
                at = siblings.index(block[-1]) + 1
                siblings[at:at] = copies
            if "ids" in op:
                return [copies[block.index(o)]["id"] for o in chosen]
            return new["id"]
        else:
            raise ValueError(f"Unsupported operation on {ident}")
    return ident


def diagnostic(files, error):
    where, _, reason = str(error).partition(": ")
    path, _, rest = where.partition(".json")
    path += ".json"
    doc = files.get(path)
    result = dict(file=path if doc is not None else None, field=rest.lstrip("/"), reason=reason or str(error))
    if isinstance(doc, dict):
        result["scene"] = doc.get("id")
        match = re.match(r"/objects/(\d+)", rest)
        if match:
            obj = doc["objects"][int(match[1])]
            if isinstance(obj, dict):
                result["object"] = obj.get("id")
    return result


def exclusive(method):
    @wraps(method)
    def locked(self, *args, **kwargs):
        self.cache.mkdir(parents=True, exist_ok=True)
        with (self.cache / "writer.lock").open("a+b") as lock:
            try:
                platform_io.lock_flash(lock)
            except BlockingIOError as exc:
                raise ValueError("Another editor is writing this project") from exc
            self.guard()
            return method(self, *args, **kwargs)
    return locked


class Editor:
    def __init__(self, root):
        self.root = root = root.resolve()
        self.pin = sdk.metadata(root)["sdk"]
        key = hashlib.sha256(str(root).encode()).hexdigest()
        self.cache = sdk.home() / "studio" / "editor" / key
        self.draft = self.cache / "draft.json"
        self.revision = self.revision_on_disk()
        self.pending = self.revision is not None
        self.created = set()
        self.base = self.disk()
        self.files = scenes.documents(root)
        check(self.base == self.disk(), "project", "changed while opening")
        self.undo, self.redo = [], []

    def revision_on_disk(self):
        return hashlib.sha256(self.draft.read_bytes()).digest() if self.draft.exists() else None

    def guard(self):
        check(self.revision == self.revision_on_disk(), "draft", "changed in another editor")

    def disk(self):
        names = ["game.json", "studio.json", "assets.json"]
        names.extend(p.relative_to(self.root).as_posix() for p, _ in scenes.paths(self.root))
        result = {}
        for name in names:
            path = self.root / name
            check(not path.is_symlink(), name, "symlink")
            if path.exists():
                result[name] = path.read_bytes().decode()
        return result

    def validate(self, files, old=None):
        for name in files:
            path = self.root / name
            check(name in ("studio.json", "assets.json") or
                  (name.startswith("scenes/") and name.endswith(".scene.json")) or
                  (name.startswith("prefabs/") and name.endswith(".prefab.json")), name, "invalid filename")
            check(".." not in Path(name).parts and "\\" not in name and ":" not in name
                  and path.resolve().is_relative_to(self.root) and not path.is_symlink(), name, "unsafe path")
        return scenes.Index(self.root, self.pin, files, old)

    def state(self):
        return dict(files=self.files, dirty=self.dirty(), recovery=self.pending, problems=self.wrong(),
                    undo=len(self.undo), redo=len(self.redo))

    def wrong(self):
        """What keeps the draft from starting; it can be edited all the same."""
        try:
            return self.validate(self.files).problems()
        except (ValueError, KeyError, AttributeError, TypeError):
            return []  # shown by validate itself

    def dirty(self):
        removed = self.created.intersection(self.base).difference(self.files)
        return sorted(removed) + [name for name, value in self.files.items()
                if name not in self.base or json.loads(self.base[name]) != value]

    def compare(self):
        disk = self.disk()
        changes = {}
        for name in self.base.keys() | disk.keys():
            if self.base.get(name) != disk.get(name):
                proposed = encode(self.files[name]) if name in self.files else self.base.get(name, "")
                changes[name] = "".join(difflib.unified_diff(disk.get(name, "").splitlines(True),
                                                           proposed.splitlines(True), "disk", "draft"))
        return changes

    @exclusive
    def recover(self):
        check(self.pending, "draft", "nothing to recover")
        data = scenes.read(self.draft)
        self.validate(data["files"])
        self.base, self.files = data["base"], data["files"]
        self.created = set(data["created"])
        # A terminated process may already have installed some of the journal.
        disk = self.disk()
        for name in self.dirty():
            if name in self.files and disk.get(name) == encode(self.files[name]):
                if name not in self.base:
                    self.created.add(name)
                self.base[name] = disk[name]
            elif name not in self.files and name not in disk:
                self.base.pop(name, None)
        self.pending = False
        self.undo.clear()
        self.redo.clear()
        return dict(self.state(), conflicts=self.compare())

    @exclusive
    def discard(self):
        self.clear()

    def clear(self):
        self.draft.unlink(missing_ok=True)
        self.revision = None
        self.pending = False

    @exclusive
    def commit(self, candidate, history):
        self.validate(candidate)
        text = encode(dict(base=self.base, files=candidate, created=sorted(self.created)))
        atomic(self.draft, text)
        self.revision = hashlib.sha256(text.encode()).digest()
        history.append(self.files)
        del history[:-50]
        self.files = candidate

    def apply(self, changes):
        check(isinstance(changes, list) and changes, "changes", "expected nonempty list")
        files = deepcopy(self.files)
        try:
            ids = [change(files, deepcopy(op), self.root) for op in changes]
            # What the files brought may stay until it is replaced; nothing unfit is added.
            self.validate(files, {i["id"] for i, _ in entries(self.files) if "type" in i and components.unfit(i)})
            for op in changes:
                if op["op"] == "import":
                    self.preview(op["id"], files)
            if files == self.files:
                return dict(applied=True, ids=ids, dirty=self.dirty())
            self.commit(files, self.undo)
        except (KeyError, AttributeError, IndexError, TypeError) as exc:
            raise ValueError(f"Invalid editor operation: {exc}") from exc
        except ValueError as exc:
            return dict(applied=False, diagnostic=diagnostic(files, exc))
        self.redo.clear()
        return dict(applied=True, ids=ids, dirty=self.dirty())

    def step(self, direction):
        source, target = (self.undo, self.redo) if direction == "undo" else (self.redo, self.undo)
        check(source, direction, "empty history")
        self.commit(source[-1], target)
        source.pop()
        return self.state()

    @exclusive
    def save(self):
        conflicts = self.compare()
        if conflicts:
            return dict(saved=False, conflicts=conflicts)
        self.validate(self.files)
        names = self.dirty()
        # Save definitions before the manifest that points to them. The journal
        # survives interrupted saves so the next process can compare and recover.
        for name in sorted(names, key=lambda n: n == "studio.json"):
            path = self.root / name
            if (path.read_bytes().decode() if path.exists() else None) != self.base.get(name):
                return dict(saved=False, conflicts=self.compare())
            if name not in self.files:
                check(name in self.created and (name == "assets.json" or
                      re.fullmatch(r"(?:scenes/(?:[^/]+/)*[A-Za-z_][A-Za-z0-9_-]*\.scene|"
                                   r"prefabs/[A-Za-z_][A-Za-z0-9_-]*\.prefab)\.json", name))
                      and path.resolve().is_relative_to(self.root), name, "cannot undo creation")
                path.unlink()
                del self.base[name]
                continue
            if name not in self.base:
                self.created.add(name)
            text = encode(self.files[name])
            atomic(path, text)
            self.base[name] = text
        self.clear()
        return dict(saved=True, files=names)

    def preview(self, id, files=None):
        from .scene_preview import convert
        files = self.files if files is None else files
        self.validate(files)
        return convert(self, files, id)
