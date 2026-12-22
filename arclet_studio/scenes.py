"""Version 1 authoring data. The game entry point remains owned by the author."""
import hashlib
import json
from pathlib import Path
import re

import arclet_sdk as sdk

FORMATS = {"0.2.1": 1, "0.2.2": 1, "0.2.3": 1}
ID = re.compile(r"[A-Za-z_][A-Za-z0-9_-]*")
BUTTONS = ("a", "b", "left", "right", "up", "down")


def check(ok, where, reason):
    if not ok:
        raise ValueError(f"{where}: {reason}")


def fields(data, where, required, optional=()):
    check(isinstance(data, dict), where, "expected object")
    missing = set(required) - data.keys()
    extra = data.keys() - set(required) - set(optional)
    check(not missing and not extra, where, f"missing {sorted(missing)}, unknown {sorted(extra)}")


def read(path):
    check(not path.is_symlink(), path, "symlink")
    def unique(pairs):
        obj = dict(pairs)
        check(len(obj) == len(pairs), path, "duplicate JSON key")
        return obj
    try:
        return json.loads(path.read_text(encoding="utf-8"), object_pairs_hook=unique)
    except (json.JSONDecodeError, RecursionError) as exc:
        raise ValueError(f"{path}: invalid JSON") from exc


def version(data, pin, where):
    value = data.get("schema")
    check(type(value) is int and isinstance(pin, str) and value == FORMATS.get(pin), where,
          f"unsupported schema {value} for SDK {pin}")


def paths(root):
    for folder, kind in (("scenes", "scene"), ("prefabs", "prefab")):
        base = root / folder
        check(not base.is_symlink(), folder, "symlink")
        for path in sorted(base.rglob(f"*.{kind}.json")):
            check(not path.is_symlink() and path.resolve().is_relative_to(root), path, "external file")
            yield path, kind


def acyclic(edges):
    done = set()
    for node in edges:
        pending = set()
        while node in edges and node not in done:
            target, where = edges[node]
            check(node not in pending, where, "nesting cycle")
            pending.add(node)
            node = target
        done.update(pending)


class Index:
    def __init__(self, root, pin, files=None):
        root = root.resolve()
        self.items, self.uses, self.transitions = {}, {}, {}
        self.refs, self.parents, self.includes = [], {}, {}
        self.root = root
        if files is None:
            files = documents(root)
        data = files["studio.json"]
        fields(data, "studio.json", ("schema", "start", "assets"), ("runtime",))
        self.runtime = None
        if "runtime" in data:
            self.runtime = self.settings(data["runtime"])
        version(data, pin, "studio.json")
        self.start = data["start"]
        self.ref(self.start, "scene", "studio.json/start")
        self.assets(root, data["assets"], files.get("assets.json", []))
        for path, document in files.items():
            if path.endswith((".scene.json", ".prefab.json")):
                kind = "scene" if path.endswith(".scene.json") else "prefab"
                self.document(document, kind, path, pin)
        for target, kind, where, scope in self.refs:
            item = self.items.get(target)
            check(item and item["kind"] == kind and (not scope or scope == item["scope"]),
                  where, f"missing {kind} {target}")
            self.uses.setdefault(target, []).append(where)
        acyclic(self.parents)
        # Multiple objects can include different prefabs in the same document.
        remaining = {doc: set(children) for doc, children in self.includes.items()}
        while remaining:
            ready = [doc for doc, children in remaining.items() if not children.intersection(remaining)]
            check(ready, next(iter(remaining)), "prefab nesting cycle")
            for doc in ready:
                del remaining[doc]

    def source(self, source, at):
        check(isinstance(source, str) and source.startswith("scripts/") and source.endswith(".cpp")
              and "\\" not in source and ".." not in source.split("/")
              and (self.root / source).resolve().is_relative_to(self.root)
              and (self.root / source).is_file(), at, "expected project scripts/*.cpp")

    def settings(self, settings):
        at = "studio.json/runtime"
        fields(settings, at, (), ("scripts", "spare", "metrics"))
        spare = settings.get("spare", 0)
        check(type(spare) is int and 0 <= spare <= 65535, at + "/spare", "expected uint16")
        check(type(settings.get("metrics", False)) is bool, at + "/metrics", "expected boolean")
        scripts = settings.get("scripts", {})
        check(isinstance(scripts, dict), at, "expected script registry")
        types = set()
        for source, spec in scripts.items():
            where = at + "/scripts/" + source
            self.source(source, where)
            fields(spec, where, ("type", "fields"))
            name = spec["type"]
            check(isinstance(name, str) and re.fullmatch(r"[a-zA-Z_]\w*", name, re.ASCII)
                  and name not in types, where, "invalid or duplicate C++ type")
            types.add(name)
            check(isinstance(spec["fields"], dict), where, "expected field map")
            for key, kind in spec["fields"].items():
                check(re.fullmatch(r"[a-zA-Z_]\w*", key, re.ASCII) and kind in ("int", "bool", "object"),
                      where, "expected int, bool or object field")
        return scripts

    def add(self, ident, kind, where, scope=None):
        check(isinstance(ident, str) and ID.fullmatch(ident), where, "invalid ID")
        check(ident not in self.items, where, f"duplicate ID {ident}")
        self.items[ident] = dict(kind=kind, location=where, scope=scope)
        return ident

    def ref(self, target, kind, where, scope=None):
        check(isinstance(target, str), where, "expected ID")
        self.refs.append((target, kind, where, scope))

    def assets(self, root, bindings, entries):
        check(isinstance(bindings, dict), "studio.json/assets", "expected ID to SDK name map")
        if not bindings:
            return
        check(isinstance(entries, list), "assets.json", "expected array")
        names = {}
        for i, entry in enumerate(entries):
            name = entry.get("name") if isinstance(entry, dict) else None
            check(isinstance(name, str) and name not in names, f"assets.json/{i}", "invalid or duplicate name")
            names[name] = entry
        used = set()
        for ident, name in bindings.items():
            where = "studio.json/assets/" + ident
            self.add(ident, "asset", where)
            check(isinstance(name, str) and name in names and name not in used, where, "missing or duplicate SDK asset")
            used.add(name)
            entry = names[name]
            check(entry.get("type") in ("image", "sprite"), where, "expected sprite or image")
            for key in ("file", "mono_file"):
                if key == "mono_file" and key not in entry:
                    continue
                value = entry.get(key)
                check(isinstance(value, str) and not Path(value).is_absolute()
                      and (root / value).resolve().is_relative_to(root) and (root / value).is_file(),
                      where, f"missing or external {key}")

    def document(self, data, kind, path, pin):
        fields(data, path, ("schema", "id", "name", "objects"))
        version(data, pin, path)
        doc = self.add(data["id"], kind, path)
        check(isinstance(data["name"], str) and isinstance(data["objects"], list), path, "invalid name or objects")
        for i, obj in enumerate(data["objects"]):
            at = f"{path}/objects/{i}"
            # SDK 0.2.1 knows no hidden objects.
            fields(obj, at, ("id", "name", "components"), ("parent", "prefab", *(["visible"] if pin != "0.2.1" else [])))
            check(type(obj.get("visible", True)) is bool, at + "/visible", "expected boolean")
            oid = self.add(obj["id"], "object", at, doc)
            check(isinstance(obj["name"], str) and isinstance(obj["components"], list), at, "invalid name or components")
            if "parent" in obj:
                self.ref(obj["parent"], "object", at + "/parent", doc)
                self.parents[oid] = obj["parent"], at + "/parent"
            if "prefab" in obj:
                self.ref(obj["prefab"], "prefab", at + "/prefab")
                self.includes.setdefault(doc, set()).add(obj["prefab"])
            if self.runtime is not None:
                for single in ("Sprite", "Script"):
                    check(sum(isinstance(c, dict) and c.get("type") == single for c in obj["components"]) <= 1,
                          at + "/components", f"only one {single} per object")
            for j, component in enumerate(obj["components"]):
                self.component(component, f"{at}/components/{j}", doc, kind)

    def component(self, c, at, doc, kind):
        types = {"Position2D": ("x", "y"), "Sprite": ("asset",), "Script": ("source",), "Transition": ("button", "target")}
        name = c.get("type") if isinstance(c, dict) else None
        check(isinstance(name, str) and name in types, at, "unknown component")
        fields(c, at, ("id", "type", *types[name]), ("values",) if name == "Script" and self.runtime is not None else ())
        self.add(c["id"], "component", at, doc)
        if name == "Position2D":
            for key in ("x", "y"):
                check(type(c[key]) is int, at + "/" + key, "expected integer coordinate")
        elif name == "Sprite":
            self.ref(c["asset"], "asset", at + "/asset")
        elif name == "Script":
            source = c["source"]
            self.source(source, at + "/source")
            if self.runtime is not None:
                check(source in self.runtime, at + "/source", "unregistered script")
                spec = self.runtime[source]["fields"]
                values = c.get("values", {})
                fields(values, at + "/values", spec)
                for key, field_type in spec.items():
                    value = values[key]
                    where = at + "/values/" + key
                    if field_type == "object":
                        self.ref(value, "object", where, doc)
                    elif field_type == "bool":
                        check(type(value) is bool, where, "expected bool")
                    else:
                        check(type(value) is int and -2147483648 <= value <= 2147483647, where, "expected int32")
        else:
            check(kind == "scene" and c["button"] in BUTTONS, at, "expected scene button")
            key = doc, c["button"]
            check(key not in self.transitions, at, "ambiguous transition")
            self.ref(c["target"], "scene", at + "/target")
            self.transitions[key] = c["target"]

    def references(self, id):
        check(isinstance(id, str) and id in self.items, "id", "unknown ID")
        return dict(self.items[id], uses=self.uses.get(id, []))

    def trace(self, buttons):
        check(isinstance(buttons, list), "buttons", "expected array")
        route = [self.start]
        for button in buttons:
            check(button in BUTTONS, "buttons", "unknown input")
            route.append(self.transitions.get((route[-1], button), route[-1]))
        return route


def documents(root):
    root = root.resolve()
    files = {"studio.json": read(root / "studio.json")}
    if (root / "assets.json").exists():
        files["assets.json"] = read(root / "assets.json")
    for path, _ in paths(root):
        files[path.relative_to(root).as_posix()] = read(path)
    return files


def index(root):
    return Index(root, sdk.metadata(root).get("sdk"))


def initialize(root, confirm=None):
    root = root.resolve()
    raw = (root / "game.json").read_bytes()
    version({"schema": 1}, sdk.metadata(root).get("sdk"), "game.json")
    check(not list(paths(root)), root, "existing scene or prefab")
    files = {"scenes/main.scene.json": dict(schema=1, id="main", name="Main", objects=[]),
             "studio.json": dict(schema=1, start="main", assets={})}
    folders = []
    for name in ("scenes", "prefabs", "scripts", "assets"):
        path = root / name
        check(not path.is_symlink() and (not path.exists() or path.is_dir()), path, "unsafe directory")
        if not path.exists():
            folders.append(name)
    for name in files:
        path = root / name
        check(not path.exists() and not path.is_symlink(), path, "file already exists")
    preview = dict(create=files, directories=folders)
    token = hashlib.sha256(str(root).encode() + raw + json.dumps(preview).encode()).hexdigest()
    if confirm is None:
        return dict(preview, confirm=token)
    check(confirm == token, root, "preview changed")
    created = []
    try:
        for folder in folders:
            (root / folder).mkdir()
            created.append(root / folder)
        for name, data in files.items():
            path = root / name
            with path.open("x", encoding="utf-8", newline="\n") as out:
                created.append(path)
                json.dump(data, out, indent=2)
                out.write("\n")
    except OSError:
        for path in reversed(created):
            if path.is_dir():
                if not any(path.iterdir()):
                    path.rmdir()
            else:
                path.unlink(missing_ok=True)
        raise
    return preview
