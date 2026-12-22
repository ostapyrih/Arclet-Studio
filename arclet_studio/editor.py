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
from . import platform_io, scenes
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


def clone(objects):
    """Copies with fresh IDs. Links among the copies follow them."""
    copies = deepcopy(objects)
    fresh = {o["id"]: "id_" + uuid4().hex for o in copies}
    for obj in copies:
        obj["id"] = fresh[obj["id"]]
        if obj.get("parent") in fresh:
            obj["parent"] = fresh[obj["parent"]]
        for c in obj["components"]:
            c["id"] = "id_" + uuid4().hex
            for key, value in c.get("values", {}).items():
                if isinstance(value, str) and value in fresh:
                    c["values"][key] = fresh[value]
    return copies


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
    obj.pop("parent", None)
    if parent:
        obj["parent"] = parent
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


def change(files, op):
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
        drawn = {e["name"] for e in op["entries"] if e["type"] in ("sprite", "image")}
        bound = next((i for i, n in bindings.items() if n == name), None) if name else None
        if bound is not None and renamed in drawn:
            bindings[bound] = renamed
        elif bound is not None:
            del bindings[bound]
        elif renamed in drawn and renamed not in bindings.values():
            taken = set(bindings) | {i["id"] for i, _ in entries(files)}
            number, free = 2, renamed + "_art"
            while free in taken:
                free, number = f"{renamed}_art_{number}", number + 1
            bindings[free] = renamed
        files["assets.json"] = op["entries"]
    elif action == "register":
        runtime = files["studio.json"].get("runtime")
        check(isinstance(runtime, dict), "studio.json/runtime", "enable scene runtime first")
        registry = runtime.setdefault("scripts", {})
        check(op["source"] not in registry, "studio.json/runtime/scripts", "already registered")
        registry[op["source"]] = dict(type=ident, fields=op["fields"])
    elif action == "fields":
        registry = (files["studio.json"].get("runtime") or {}).get("scripts", {})
        source = op["source"]
        check(source in registry, "studio.json/runtime/scripts", "unknown script")
        before, now = registry[source]["fields"], op["fields"]
        check(isinstance(now, dict), "fields", "expected a field map")
        registry[source]["fields"] = now
        # Objects keep the values that still fit. A new link starts at the object itself.
        for doc, siblings in list(entries(files)):
            for c in doc["components"] if siblings is not None and "components" in doc else ():
                if c["type"] == "Script" and c["source"] == source:
                    old = c.get("values", {})
                    empty = dict(int=0, bool=False, object=doc["id"])
                    c["values"] = {k: old[k] if k in old and before.get(k) == t else empty.get(t)
                                   for k, t in now.items()}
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
                  and (key in item or key in ("prefab", "parent", "visible")), ident, "invalid field")
            if key in ("prefab", "parent") and op["value"] is None:
                item.pop(key, None)
            else:
                item[key] = op["value"]
        elif action == "add":
            item["objects" if "objects" in item else "components"].append(op["value"])
        elif action == "remove" and siblings is not None:
            gone = family(siblings, item) if "components" in item else [item]
            siblings[:] = [o for o in siblings if o not in gone]
        elif action == "move" and "components" in item:
            move(siblings, item, op)
        elif action in ("copy", "duplicate") and "components" in item:
            block = family(siblings, item)
            copies = clone(block)
            new = copies[block.index(item)]
            if action == "copy":
                destination, _ = find(files, op["scene"])
                new.pop("parent", None)
                destination["objects"].extend(copies)
            else:
                at = siblings.index(block[-1]) + 1
                siblings[at:at] = copies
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

    def validate(self, files):
        for name in files:
            path = self.root / name
            check(name in ("studio.json", "assets.json") or
                  (name.startswith("scenes/") and name.endswith(".scene.json")) or
                  (name.startswith("prefabs/") and name.endswith(".prefab.json")), name, "invalid filename")
            check(".." not in Path(name).parts and "\\" not in name and ":" not in name
                  and path.resolve().is_relative_to(self.root) and not path.is_symlink(), name, "unsafe path")
        return scenes.Index(self.root, self.pin, files)

    def state(self):
        return dict(files=self.files, dirty=self.dirty(), recovery=self.pending,
                    undo=len(self.undo), redo=len(self.redo))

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
            ids = [change(files, deepcopy(op)) for op in changes]
            self.validate(files)
            for op in changes:
                if op["op"] == "import":
                    self.preview(op["id"], files)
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
                      re.fullmatch(r"scenes/(?:[^/]+/)*[A-Za-z_][A-Za-z0-9_-]*\.scene\.json", name))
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
