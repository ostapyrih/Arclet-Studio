"""Version 1 authoring data. The game entry point remains owned by the author."""
import hashlib
import json
from pathlib import Path
import re

import arclet_sdk as sdk
from . import check_sdk, components, space
from .components import BOUND, NAME as ID


FILES = ("studio.json", "assets.json", "scenes/", "prefabs/")


def check(ok, where, reason):
    if not ok:
        raise ValueError(f"{where}: {reason}")


def fields(data, where, required, optional=()):
    check(isinstance(data, dict), where, "expected object")
    missing = set(required) - data.keys()
    extra = data.keys() - set(required) - set(optional)
    if where == "studio.json" and "scenes" in extra:
        raise ValueError("studio.json: Studio did not write this file. It has no list of \"scenes\": they are the files "
                         "scenes/*.scene.json. Its fields are schema, start, assets and runtime")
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


def listed(entries):
    """The assets of a game, in the only form the SDK reads."""
    check(isinstance(entries, list), "assets.json",
          'expected a list such as [{"type": "sprite", "name": "hero", "file": "assets/hero.png"}]')
    for i, entry in enumerate(entries):
        check(isinstance(entry, dict) and isinstance(entry.get("type"), str) and isinstance(entry.get("name"), str),
              f"assets.json/{i}", "expected an object with type, name and file")
    return entries


def entry_point(root):
    """The source with the game's own game_main, which replaces scenes."""
    for path in sorted(root.rglob("*")):
        inside = path.relative_to(root)
        if (path.suffix.lower() not in (".c", ".cpp", ".cc", ".cxx") or inside.parts[0] in ("build", "dist", "studio")
                or any(p.startswith(".") for p in inside.parts) or path.is_symlink() or not path.is_file()):
            continue
        text = re.sub(r"//[^\n]*|/\*.*?\*/", "", path.read_text(encoding="utf-8", errors="replace"), flags=re.S)
        if re.search(r"\bgame_main\s*\(", text):
            return inside.as_posix()


def use(root):
    """A game is made in one of two ways: of "scenes" when it has studio.json, else of "code".

    Also tells what is wrong with the scenes."""
    if not (root / "studio.json").is_file():
        return "code", None
    try:
        own = entry_point(root)
        check(not own, "studio.json", f"a game is made of scenes or of its own code, not both, and {own} has game_main. "
              "To keep the code, remove studio.json and scenes. To use scenes, move the behaviour into scripts and remove game_main")
        index(root)
    except (ValueError, KeyError, AttributeError, TypeError) as error:
        text = str(error)
        return "scenes", text if text.startswith(FILES) else "studio.json: " + text
    return "scenes", None


def inspect(root):
    """Before a build: what is wrong with the project files, instead of an error inside the compiler."""
    if (root / "assets.json").is_file():
        listed(read(root / "assets.json"))
    way, problem = use(root)
    if problem:
        raise ValueError(problem)
    if way == "scenes" and not space.ready(sdk.metadata(root)):
        for path, document in documents(root).items():
            for obj in document.get("objects", ()) if path.endswith((".scene.json", ".prefab.json")) else ():
                check(space.own(obj) is None, "game.json", f"{path} has objects in 3D, so requires.features needs \"3d\"")
    if way == "scenes":
        wrong = index(root).problems()
        more = f" (and {len(wrong) - 1} more: open the scenes, a red number shows them)" if len(wrong) > 1 else ""
        check(not wrong, *([wrong[0]["file"], wrong[0]["reason"] + more] if wrong else ("", "")))


def version(data, pin, where):
    check_sdk(pin)
    value = data.get("schema")
    check(type(value) is int and value == 1, where, f"unsupported schema {value}")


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
    def __init__(self, root, pin, files=None, old=None):
        """`old` has the IDs of components that may stay unfit. Without it all may: a file is as it is."""
        root = root.resolve()
        self.items, self.uses, self.docs = {}, {}, {}
        self.refs, self.parents, self.includes = [], {}, {}
        self.bound, self.held, self.changed = {}, {}, []
        self.sizes = {}
        self.unfit, self.old = {}, old
        self.root = root
        if files is None:
            files = documents(root)
        data = files["studio.json"]
        fields(data, "studio.json", ("schema", "start", "assets", "runtime"))
        version(data, pin, "studio.json")
        self.numbers = self.game_values(data["runtime"])
        self.runtime = self.settings(data["runtime"])
        self.start = data["start"]
        self.ref(self.start, "scene", "studio.json/start")
        self.assets(root, data["assets"], files.get("assets.json", []))
        for path, document in files.items():
            if path.endswith(".prefab.json") and isinstance(document, dict) and isinstance(document.get("objects"), list):
                self.sizes[document.get("id")] = len(document["objects"])
        for path, document in files.items():
            if path.endswith((".scene.json", ".prefab.json")):
                kind = "scene" if path.endswith(".scene.json") else "prefab"
                self.document(document, kind, path, pin)
        for where, prefab, changes, doc in self.changed:
            self.overrides(where, prefab, changes, doc)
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

    def game_values(self, settings):
        """The numbers all scenes share."""
        values, at = settings.get("values", {}) if isinstance(settings, dict) else {}, "studio.json/runtime/values"
        check(isinstance(values, dict) and len(values) <= 256, at, "expected up to 256 numbers by name")
        for name, spec in values.items():
            where = f"{at}/{name}"
            check(re.fullmatch(r"[A-Za-z_][A-Za-z0-9_]{0,30}", name), where, "use up to 31 Latin letters, digits and _")
            fields(spec, where, ("start", "save"))
            components.check(spec["start"], components.FIELDS["int"], where + "/start", None)
            components.check(spec["save"], components.flag(), where + "/save", None)
        check(sum(spec["save"] for spec in values.values()) <= 64, at, "at most 64 numbers are saved")
        return values

    def single(self, prefab, at):
        """What appears during the game is one object."""
        size = self.sizes.get(prefab, 1)
        check(size == 1, at, f"{prefab} has {size} objects. What appears during the game is a prefab of one object")

    def settings(self, settings):
        at = "studio.json/runtime"
        fields(settings, at, (), ("scripts", "spare", "metrics", "values"))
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
                check(re.fullmatch(r"[a-zA-Z_]\w*", key, re.ASCII) and kind in components.FIELDS,
                      where, f"{key}: expected one of " + ", ".join(components.FIELDS))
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
        listed(entries)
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
            check(entry.get("type") in BOUND, where, "expected " + ", ".join(BOUND))
            self.bound[ident] = entry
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
            fields(obj, at, ("id", "name", "components"), ("parent", "prefab", "overrides", "visible"))
            check(type(obj.get("visible", True)) is bool, at + "/visible", "expected boolean")
            oid = self.add(obj["id"], "object", at, doc)
            check(isinstance(obj["name"], str) and isinstance(obj["components"], list), at, "invalid name or components")
            if "parent" in obj:
                self.ref(obj["parent"], "object", at + "/parent", doc)
                self.parents[oid] = obj["parent"], at + "/parent"
            if "prefab" in obj:
                self.ref(obj["prefab"], "prefab", at + "/prefab")
                self.includes.setdefault(doc, set()).add(obj["prefab"])
            if "overrides" in obj:
                check("prefab" in obj and isinstance(obj["overrides"], dict), at + "/overrides", "only for a prefab")
                self.changed.append((at + "/overrides", obj["prefab"], obj["overrides"], doc))
            for j, component in enumerate(obj["components"]):
                self.component(component, f"{at}/components/{j}", doc, kind)
            self.together(obj["components"], at + "/components")
        self.docs[doc] = data, path, kind
        self.spaces(data["objects"], path, kind)
        if kind == "scene":
            for single in components.SINGLE:
                check(sum(c["type"] == single for o in data["objects"] for c in o["components"]) <= 1, path,
                      f"only one {single} per scene")
            check(sum(bool(c.get("first")) for o in data["objects"] for c in o["components"] if c["type"] in components.CAMERAS) <= 1,
                  path, "only one camera is the first")

    def spaces(self, objects, path, kind):
        """An object is in 3D when it or a parent has a Position3D. Its other components must fit."""
        known = {o["id"]: o for o in objects}
        for i, obj in enumerate(objects):
            above, deep, seen = obj, False, set()
            while above is not None and above["id"] not in seen:
                seen.add(above["id"])
                deep = deep or any(c["type"] == "Position3D" for c in above["components"])
                above = known.get(above.get("parent"))
            for j, c in enumerate(obj["components"]):
                at = f"{path}/objects/{i}/components/{j}"
                check(not deep or c["type"] not in components.FLAT, at,
                      f"{c['type']} is for flat objects, and this one is in 3D: it or its parent has a Position3D")
                # The instance of a prefab may bring the place.
                check(deep or kind == "prefab" or c["type"] not in components.SPACE, at,
                      f"{c['type']} is for objects in 3D: add a Position3D first")

    def together(self, found, at):
        found = [c for c in found if c["id"] not in self.unfit]
        types = [c["type"] for c in found]
        for name in set(types).difference(components.SEVERAL):
            check(types.count(name) == 1, at, f"only one {name} per object")
        check(len(set(types).intersection(components.LOOKS)) <= 1, at, "only one of Sprite, Tiles, Animation and Shape per object")
        check("Body" not in types or "Box" in types, at, "Body needs a Box: its size for walls and floors")
        check(not {"Body", "Path"} <= set(types), at, "only one of Body and Path per object")
        check(types.count("Script") <= 8 and types.count("Event") <= 16, at, "at most 8 scripts and 16 events per object")
        sources = [c.get("source") for c in found if c["type"] == "Script"]
        check(len(set(sources)) == len(sources), at, "this object already has this script")

    def problems(self):
        """What a draft may have for a while, but the game cannot start with."""
        found = []

        def note(path, obj, component, reason):
            found.append(dict(file=path, object=obj["id"] if obj else None, component=component, reason=reason))

        for doc, (data, path, _) in self.docs.items():
            for obj in data["objects"]:
                for c in obj["components"]:
                    if c["id"] in self.unfit:
                        note(path, obj, c["id"], self.unfit[c["id"]])
                        found[-1]["unfit"] = True

        def holds(obj):
            """The types of components of an object, with those of its prefab."""
            types = {c["type"] for c in obj["components"]}
            return types | (holds(self.docs[obj["prefab"]][0]["objects"][0]) if self.includes_objects(obj) else set())

        def deep(doc):
            """The first object of a document that is in 3D."""
            for obj in self.docs[doc][0]["objects"]:
                if any(c["type"] == "Position3D" for c in obj["components"]) or "prefab" in obj and deep(obj["prefab"]):
                    return obj

        needs = dict(touch=({"Box", "Box3D"}, "a touch needs a Box or a Box3D: the area of the object"),
                     press=({"Button"}, "a press needs a Button"), wall=({"Body"}, "a wall needs a Body"))
        needs["leave"] = needs["touch"]
        for doc, (data, path, kind) in self.docs.items():
            if kind == "scene" and (first := deep(doc)):
                eyes = any(c["type"] == "Camera3D" for o in data["objects"] for c in o["components"])
                if not eyes:
                    note(path, first, None, f"{first['name']} is in 3D, and the scene has no Camera3D to see it with")
            objects = {o["id"]: o for o in data["objects"]}
            for obj in data["objects"]:
                own = holds(obj)
                for c in obj["components"]:
                    if c["type"] != "Event" or c["id"] in self.unfit:
                        continue
                    if c["when"] in needs and not needs[c["when"]][0] & own:
                        note(path, obj, c["id"], needs[c["when"]][1])
                    if c["when"] == "button" and not c.get("button"):
                        note(path, obj, c["id"], "choose a button")
                    if c["when"] == "number" and not c.get("value"):
                        note(path, obj, c["id"], "choose a number of the game")
                    for act in c["do"]:
                        who = act.get("who", "self")
                        if who == "other":
                            if c["when"] not in ("touch", "leave"):
                                note(path, obj, c["id"], "only a touch has another object")
                            continue
                        target = obj if who == "self" else objects[act["object"]]
                        has = own if who == "self" else holds(target)
                        need = dict(burst={"Particles"}, camera=set(components.CAMERAS), call={"Script"}).get(
                            act["do"], {act["component"]} if "component" in act else set())
                        if need and not need & has:
                            note(path, obj, c["id"], f"{act['do']}: {target['name']} has no {' or '.join(sorted(need))}")
        return found

    def includes_objects(self, obj):
        return "prefab" in obj and bool(self.docs[obj["prefab"]][0]["objects"])

    def component(self, c, at, doc, kind):
        name = c.get("type") if isinstance(c, dict) else None
        check(isinstance(name, str), at, "expected a component with a type")
        if reason := components.unfit(c):
            check("id" in c, at, "missing id")
            check(self.old is None or c["id"] in self.old, at, reason)
            self.add(c["id"], "component", at, doc)
            self.held[c["id"]] = c, doc
            self.unfit[c["id"]] = reason
            return
        check(kind == "scene" or name not in components.SCENE_ONLY, at, f"{name} belongs to a scene, not to a prefab")
        check("id" in c, at, "missing id")
        self.add(c["id"], "component", at, doc)
        self.held[c["id"]] = c, doc
        self.values(c, at, doc)

    def values(self, c, at, scope):
        def ref(kind, target, where, types):
            if kind == "value":
                check(target in self.numbers, where, f"the game has no number {target}")
            else:
                if kind == "prefab":
                    self.single(target, where)
                self.ref(target, "object" if kind == "spot" else kind, where, scope if kind == "object" else None)
            if types and target in self.bound:
                found = self.bound[target]["type"]
                check(found in types, where, f"expected {' or '.join(types)}, not {found}")

        for key, spec in components.COMPONENTS[c["type"]].items():
            if spec["kind"] != "script" and (key in c or "usual" not in spec):
                components.check(c[key], spec, at + "/" + key, ref)
        if c["type"] == "Script":
            source = c["source"]
            self.source(source, at + "/source")
            check(source in self.runtime, at + "/source", "unregistered script")
            spec = self.runtime[source]["fields"]
            values = c.get("values", {})
            fields(values, at + "/values", spec)
            for key, kind in spec.items():
                components.check(values[key], components.FIELDS[kind], at + "/values/" + key, ref)
        elif c["type"] == "Tiles":
            count = self.frames(c["asset"], at + "/asset")
            check(max(map(max, components.cells(c["rows"]))) < count, at + "/rows", f"the sprite has {count} tiles")
            check(all(m["tile"] + m["count"] <= count for m in c.get("moving", ())), at + "/moving", f"the sprite has {count} tiles")
        elif c["type"] == "Sprite":
            count = self.frames(c["asset"], at + "/asset")
            check(c.get("frame", 0) < count, at + "/frame", f"the picture has {count} frames, from 0")
        elif c["type"] == "Animation":
            for i, clip in enumerate(c["clips"]):
                count = self.frames(clip["asset"], f"{at}/clips/{i}/asset")
                check(max(clip["frames"]) < count, f"{at}/clips/{i}/frames", f"the picture has {count} frames, from 0")
        elif c["type"] == "Text" and c["strings"] is not None and c["strings"] in self.bound:
            table = read(self.root / self.bound[c["strings"]]["file"])
            check(c["text"] in table.get("en", {}), at + "/text", f"no text {c['text']} in the translations")

    def frames(self, ident, at):
        entry = self.bound.get(ident)
        check(entry is not None, at, f"missing asset {ident}")
        return components.sheet(self.root / entry["file"], entry)[2] if entry["type"] == "sprite" else 1

    def overrides(self, where, prefab, changes, scope):
        """What an instance changes: checked like the component itself, with links to the instance's scene."""
        for ident, values in changes.items():
            at = where + "/" + ident
            found, doc = self.held.get(ident, (None, None))
            check(found is not None and doc == prefab, at, "no such component in the prefab")
            check(isinstance(values, dict) and values, at, "expected changed values")
            if ident in self.unfit:
                continue
            known = found.get("values", {}) if found["type"] == "Script" else components.COMPONENTS[found["type"]]
            check(values.keys() <= known.keys(), at, "unknown value")
            for key, value in values.items():
                if found["type"] == "Script":
                    spec = components.FIELDS[self.runtime[found["source"]]["fields"][key]]
                else:
                    spec = known[key]
                def ref(kind, target, place, types):
                    if kind == "value":
                        return check(target in self.numbers, place, f"the game has no number {target}")
                    if kind == "prefab":
                        self.single(target, place)
                    self.ref(target, "object" if kind == "spot" else kind, place, scope if kind == "object" else None)
                    if types and target in self.bound:
                        check(self.bound[target]["type"] in types, place, "expected " + " or ".join(types))
                components.check(value, spec, at + "/" + key, ref)

    def references(self, id):
        check(isinstance(id, str) and id in self.items, "id", "unknown ID")
        return dict(self.items[id], uses=self.uses.get(id, []))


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
    own = entry_point(root)
    check(not own, own, "this game is made of its own code: game_main draws everything. Make a new game of scenes, "
          "or first move the behaviour out of game_main and remove it")
    files = {"scenes/main.scene.json": dict(schema=1, id="main", name="Main", objects=[]),
             "studio.json": dict(schema=1, start="main", assets={}, runtime={})}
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
