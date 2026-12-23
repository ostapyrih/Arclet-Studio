"""The Project tree: what an open game holds, and new folders, scenes, scripts and assets."""
import base64
from copy import deepcopy
import json
import os
from pathlib import Path
import re
import shutil
import tempfile

import arclet_sdk as sdk
from . import scenes
from .assets import Assets, digest, originals, symbol, unused, workspace
from .editor import atomic, encode, unpack
from .scenes import check

# The rules of arclet_sdk.bundle: what is not listed is not a source of the game.
SKIP_TOP = {"build", "dist", "studio"}
SKIP = {"__pycache__", "node_modules"}
SKIP_SUFFIXES = {".arc", ".arcb", ".elf", ".o", ".pyc", ".key", ".pem"}
LIMIT = 5000
FILE_LIMIT = 4 << 20
KINDS = {"model": {".obj"},
         "script": {".c", ".cc", ".cpp", ".h", ".hpp", ".ino"},
         "image": {".png"},
         "sound": {".wav", ".song"},
         "text": {".json", ".csv", ".txt", ".md", ".bdf"}}
NAME = re.compile(r"[A-Za-z0-9_][A-Za-z0-9_-]{0,63}")
RESERVED = re.compile(r"(con|prn|aux|nul|com\d|lpt\d)", re.IGNORECASE)

SCRIPT = """#include "scene_data.h"

namespace {{
using namespace arc::scene;

void create(World &w, Actor &a) {{
}}

void update(World &w, Actor &a) {{
}}
}}  // namespace

const Behaviour game_scripts::{name} = {{create, update}};
"""


def kind(name):
    if name.endswith(".scene.json"):
        return "scene"
    if name.endswith(".prefab.json"):
        return "prefab"
    suffix = Path(name).suffix.lower()
    return next((k for k, suffixes in KINDS.items() if suffix in suffixes), "file")


def tree(root):
    """Folders and files of the game, parents first, folders before files."""
    rows = []

    def walk(folder):
        entries = sorted(os.scandir(folder), key=lambda e: (not e.is_dir(), e.name.casefold(), e.name))
        for entry in entries:
            if entry.name.startswith(".") or entry.is_symlink():
                continue
            path = Path(entry.path).relative_to(root).as_posix()
            if entry.is_dir():
                if entry.name in SKIP or folder == root and entry.name in SKIP_TOP:
                    continue
                rows.append(dict(path=path, kind="folder"))
                walk(Path(entry.path))
            elif Path(entry.name).suffix.lower() not in SKIP_SUFFIXES:
                rows.append(dict(path=path, kind=kind(entry.name)))
            check(len(rows) <= LIMIT, "project", f"more than {LIMIT} files")

    walk(root)
    known = originals(root)
    for row in rows:
        source = known.get(row["path"])
        if source and Path(source["source"]).is_file() and digest(Path(source["source"])) != source["sha256"]:
            row["changed"] = True
    start = None
    if (root / "studio.json").is_file():
        try:
            if problem := scenes.use(root)[1]:
                raise ValueError(problem)
            index = scenes.index(root)
            start = index.start
            where = {item["location"]: ident for ident, item in index.items.items()
                     if item["kind"] in ("scene", "prefab")}
            for row in rows:
                if row["path"] in where:
                    row["id"] = where[row["path"]]
        except (ValueError, KeyError, AttributeError, TypeError) as error:
            # A broken scene must not hide the files that repair it.
            return dict(entries=rows, scenes=True, start=None, problem=str(error))
    return dict(entries=rows, scenes=start is not None, start=start)


def place(root, folder):
    """An existing folder of the game, never one outside it."""
    check(isinstance(folder, str), "folder", "expected a path in the project")
    path = root
    for part in folder.split("/") if folder else []:
        check(part not in ("", ".", "..") and "\\" not in part and ":" not in part and not part.startswith("."),
              "folder", "expected a path in the project")
        path = path / part
        check(path.is_dir() and not path.is_symlink(), "folder", f"no folder {folder}")
    top = folder.split("/")[0]
    check(top not in SKIP_TOP and not SKIP.intersection(folder.split("/")), "folder", "not part of the game sources")
    return path


def source(root, path):
    """A file of the game's sources by its path, which may not exist yet."""
    check(isinstance(path, str) and path, "path", "expected a path in the project")
    folder, _, name = path.rpartition("/")
    file = place(root, folder) / name
    check(re.fullmatch(r"[A-Za-z0-9_][A-Za-z0-9_. -]{0,99}", name) and not name.endswith((".", " "))
          and not RESERVED.fullmatch(name.split(".")[0]) and file.suffix.lower() not in SKIP_SUFFIXES
          and not file.is_symlink() and not file.is_dir(), "path", "not a source file of the game")
    return file


def read(root, path):
    file = source(root, path)
    check(file.is_file(), path, "no such file")
    data = file.read_bytes()
    check(len(data) <= FILE_LIMIT, path, "larger than 4 MiB")
    try:
        return dict(path=path, bytes=len(data), text=data.decode("utf-8"))
    except UnicodeDecodeError:
        return dict(path=path, bytes=len(data), data=base64.b64encode(data).decode("ascii"))


def write(root, path, text=None, data=None):
    """Create or replace one file, all of it or nothing."""
    check(isinstance(text, str) != isinstance(data, str), "file", "expected text or base64 data")
    file = source(root, path)
    check(path not in ("studio.json", "assets.json") and kind(file.name) not in ("scene", "prefab"),
          path, "change scenes and assets in the editor")
    body = text.encode() if data is None else base64.b64decode(data, validate=True)
    check(len(body) <= FILE_LIMIT, path, "larger than 4 MiB")
    if path == "game.json":
        from . import projects
        projects.validate(root, json.loads(body))
    if not file.exists():
        fresh(file.parent, file.name)
    with tempfile.NamedTemporaryFile(dir=file.parent, prefix=".arclet-", delete=False) as out:
        temp = Path(out.name)
        out.write(body)
    try:
        temp.chmod(file.stat().st_mode & 0o777 if file.exists() else 0o644)
        temp.replace(file)
    finally:
        temp.unlink(missing_ok=True)
    return dict(path=path, bytes=len(body))


def studio_files():
    """The formats Studio keeps, with the files of its own template as the example."""
    here = Path(__file__).parent
    text = (here / "guides/studio-files.md").read_text(encoding="utf-8")
    base = here / "templates/2d"
    for file in (base / "studio.json", base / "assets.json", *sorted((base / "scenes").glob("*.json"))):
        text += f"\n`{file.relative_to(base).as_posix()}`:\n\n```json\n{file.read_text(encoding='utf-8').strip()}\n```\n"
    return text


def guide(root):
    """What an agent reads first when it opens the folder, with or without the MCP server."""
    made = []
    for name, text in (("AGENTS.md", (Path(__file__).parent / "guides/AGENTS.md").read_text(encoding="utf-8")),
                       ("CLAUDE.md", "@AGENTS.md\n")):
        if not (root / name).exists() and not (root / name).is_symlink():
            (root / name).write_text(text, encoding="utf-8", newline="\n")
            made.append(name)
    return dict(created=made)


def docs(root, name=None):
    """The guides of the SDK this game is pinned to: their list, or one of them."""
    folder = sdk.sdk_root(sdk.metadata(root).get("sdk")) / "sdk/docs/en"
    names = sorted(p.stem for p in folder.glob("*.md"))
    if name is None:
        return dict(guides=[*names, "studio-files"])
    if name == "studio-files":
        return dict(guide=name, text=studio_files())
    check(name in names, "name", "expected one of " + ", ".join([*names, "studio-files"]))
    return dict(guide=name, text=(folder / f"{name}.md").read_text(encoding="utf-8"))


def fresh(folder, name):
    """A name free on every system: Windows and macOS ignore case."""
    check(name.casefold() not in {p.name.casefold() for p in folder.iterdir()}, name, "already exists")
    return folder / name


def edit(editor, *changes):
    """Changes of the scene documents, saved at once like the file that came with them."""
    result = editor.apply(list(changes))
    check(result["applied"], changes[0]["id"], result.get("diagnostic", {}).get("reason", "invalid change"))
    try:
        saved = editor.save()
        check(saved["saved"], "project", "files changed on disk; reopen the project")
    except BaseException:
        editor.step("undo")
        if not editor.dirty():
            editor.discard()
        raise


def pictures(root, editor, folder, source):
    """The materials that a model brings in its MTL file, with their pictures as textures of the game."""
    from . import space
    found, made = space.library(source), {}
    for material in found.values():
        picture = material.get("texture")
        if picture is None:
            continue
        if picture not in made:
            assets = Assets(root, editor)
            title = re.sub(r"[^A-Za-z0-9_-]+", "_", picture.stem).strip("_-") or "texture"
            file = place(root, folder) / f"{title}.png"
            known = next((e["name"] for e in assets.entries if e["type"] == "texture" and file.is_file()
                          and root / e["file"] == file and file.read_bytes() == picture.read_bytes()), None)
            if known is None:
                file = fresh(place(root, folder), file.name)
                shutil.copyfile(picture, file)
                try:
                    known = unused(symbol(title), {e["name"] for e in assets.entries})
                    assets.apply(dict(type="texture", name=known, file=file.relative_to(root).as_posix()))
                    assets.remember(file.relative_to(root).as_posix(), picture)
                except BaseException:
                    file.unlink()
                    raise
            made[picture] = known
        material["texture"] = made[picture]
    return found


def add(root, editor, kind, folder="", name="", source=None, object=None):
    """Create one entry. `editor` returns the scene editor, or None in a game of plain code.
    A new script can go right on an object of a scene."""
    check(kind in ("folder", "scene", "script", "header", "asset"), "kind",
          "expected folder, scene, script, header or asset")
    if kind == "asset":
        check(isinstance(source, str) and Path(source).is_absolute() and Path(source).is_file(),
              "source", "expected a file to import")
        name = name or re.sub(r"[^A-Za-z0-9_-]+", "_", Path(source).stem).strip("_-") or "asset"
    check(isinstance(name, str) and NAME.fullmatch(name) and not RESERVED.fullmatch(name),
          "name", "use Latin letters, digits, _ and -")
    home = dict(scene="scenes", script="scripts", asset="assets").get(kind)
    if folder == home and (root / "studio.json").is_file():
        (root / home).mkdir(exist_ok=True)  # a new game has only the folders it needs
    where = place(root, folder)
    path = lambda file: file.relative_to(root).as_posix()
    if kind == "folder":
        made = fresh(where, name)
        check(not (where == root and name in SKIP_TOP) and name not in SKIP, name, "not part of the game sources")
        made.mkdir()
        return path(made)

    if kind == "header":
        made = fresh(where, f"{name}.h")
        made.write_text("#pragma once\n#include <arclet/arclet.h>\n", encoding="utf-8")
        return path(made)

    scene_editor = editor()
    if scene_editor is not None:
        check(not scene_editor.dirty(), "scenes", "save or discard the scene changes first")
        files = scene_editor.files
    if kind == "scene":
        check(scene_editor is not None, "studio.json", "this game is plain code and has no scenes")
        check(scenes.ID.fullmatch(name), "name", "a scene name starts with a letter")
        check(folder.split("/")[0] == "scenes", "folder", "scenes belong to the scenes folder")
        made = fresh(where, f"{name}.scene.json")
        edit(scene_editor, dict(op="create", id=name, name=name, folder=folder))
        return path(made)
    if kind == "script":
        made = fresh(where, f"{name}.cpp")
        if scene_editor is None:
            made.write_text("#include <arclet/arclet.h>\n", encoding="utf-8")
            return path(made)
        check(folder.split("/")[0] == "scripts", "folder", "scripts belong to the scripts folder")
        taken = {s["type"] for s in files["studio.json"]["runtime"].get("scripts", {}).values()}
        words = [w for w in re.split(r"[_-]+", name) if w]
        name = unused(symbol("".join(w[0].upper() + w[1:] for w in words) or "Script"), taken)
        made.write_text(SCRIPT.format(name=name), encoding="utf-8")
        changes = [dict(op="register", id=name, source=path(made), fields={})]
        if object is not None:
            changes.append(dict(op="add", id=object, value=dict(type="Script", source=path(made))))
    else:
        suffix = Path(source).suffix.lower()
        check(suffix not in SKIP_SUFFIXES, "source", "not a game asset")
        made = fresh(where, name + suffix)
        materials = pictures(root, scene_editor, folder, source) if suffix == ".obj" else {}
        shutil.copyfile(source, made)
        try:
            assets = Assets(root, scene_editor)
            entry = assets.propose(path(made))
            if entry is not None:
                for title in entry.get("materials", ()):
                    entry["materials"][title] = materials.get(title, {})
                assets.apply(entry)
            assets.remember(path(made), Path(source))
        except BaseException:
            made.unlink()
            raise
        return path(made)
    try:
        edit(scene_editor, *changes)
    except BaseException:
        made.unlink()
        raise
    return path(made)


TEXT = 256 << 10  # what the editor opens
NOTE = ".arclet-deleted.json"
FIXED = ("game.json", "studio.json", "assets.json")


def leaves(value, change, where=""):
    """The same JSON with every string passed through `change(text, where)`."""
    if isinstance(value, dict):
        return {k: leaves(v, change, f"{where}/{k}") for k, v in value.items()}
    if isinstance(value, list):
        return [leaves(v, change, f"{where}/{i}") for i, v in enumerate(value)]
    return change(value, where) if isinstance(value, str) else value


def trash():
    """Deleted files stay here, outside the game."""
    return sdk.home() / "studio" / "trash"


class Change:
    """Moves files of a game together with the places that name them, all of it or nothing."""

    def __init__(self, root):
        self.root, self.moves, self.texts, self.made = root, [], {}, []
        self.broken = scenes.use(root)[1]

    def documents(self):
        names = [n for n in FIXED if (self.root / n).is_file()]
        for name in [*names, *(p.relative_to(self.root).as_posix() for p, _ in scenes.paths(self.root))]:
            yield name, scenes.read(self.root / name)

    def write(self, name, data):
        self.texts[name] = (self.root / name).read_bytes()
        atomic(self.root / name, encode(data))

    def move(self, source, target):
        for folder in reversed([p for p in target.parents if not p.exists()]):
            folder.mkdir()
            self.made.append(folder)
        shutil.move(source, target)
        self.moves.append((source, target))

    def finish(self):
        problem = scenes.use(self.root)[1]
        check(not problem or self.broken, "file", f"the scenes still need it: {problem}")

    def undo(self):
        for source, target in reversed(self.moves):
            shutil.move(target, source)
        for name, body in self.texts.items():
            (self.root / name).write_bytes(body)
        for folder in reversed(self.made):
            folder.rmdir()

    def __enter__(self):
        return self

    def __exit__(self, kind, *_):
        if kind:
            self.undo()


def existing(root, path):
    """An entry of the project tree a person may move or delete."""
    check(isinstance(path, str) and path not in FIXED, path, "every game needs this file" if path == "game.json"
          else "Studio keeps this file" if path in FIXED else "expected a path in the project")
    file = root / path
    if not (path and file.is_dir() and not file.is_symlink()):
        file = source(root, path)
        check(file.is_file(), path, "no such file")
        return file
    return place(root, path)


def inside(file, path):
    """The files an entry stands for, by their paths in the project."""
    if file.is_file():
        return [path]
    return [f"{path}/{p.relative_to(file).as_posix()}" for p in sorted(file.rglob("*")) if p.is_file()]


def move(root, path, to):
    """Rename or move a file or folder. Scenes, assets and the Store page follow it."""
    file = existing(root, path)
    check(isinstance(to, str) and to and to != path, "to", "expected a new path in the project")
    check(not f"{to}/".startswith(f"{path}/"), "to", "a folder cannot go into itself")
    folder, _, name = to.rpartition("/")
    if file.is_dir():
        check(NAME.fullmatch(name) and not RESERVED.fullmatch(name) and name not in SKIP
              and not (not folder and name in SKIP_TOP), "to", "use Latin letters, digits, _ and -")
        target = place(root, folder) / name
    else:
        target = source(root, to)
        check(target.suffix.lower() == file.suffix.lower() and kind(name) == kind(file.name), "to", "keep the file type")
    if target.exists():
        check(target.samefile(file), to, "already exists")  # only the case of letters changes
    else:
        fresh(target.parent, name) if target.parent != file.parent or name.casefold() != file.name.casefold() else None
    names = {old: to + old[len(path):] for old in inside(file, path)}
    for old, new in names.items():
        home = dict(scene="scenes", prefab="prefabs").get(kind(old))
        check(not home or new.startswith(home + "/"), "to", f"{home} belong to the {home} folder")
    imported = originals(root)
    with Change(root) as change:
        for name, data in list(change.documents()):
            made = leaves(data, lambda text, _: names.get(text, text))
            if name == "studio.json" and isinstance(made.get("runtime"), dict) and isinstance(made["runtime"].get("scripts"), dict):
                made["runtime"]["scripts"] = {names.get(k, k): v for k, v in made["runtime"]["scripts"].items()}
            if made != data:
                change.write(name, made)
        change.move(file, target)
        change.finish()
    if imported.keys() & names.keys():
        atomic(workspace(root) / "originals.json", encode({names.get(k, k): v for k, v in imported.items()}))
    return dict(path=to)


def whose(files, where):
    """A place in the documents in the words of a person: "Hero in Level 1"."""
    path, _, rest = where.partition(".json")
    doc, match = files.get(path + ".json"), re.match(r"/objects/(\d+)", rest)
    return f"{doc['objects'][int(match[1])]['name']} in {doc['name']}" if match else where


def remove(root, path, trash):
    """Take a file or folder out of the game. It goes to `trash`; what the game still uses stays.

    An asset leaves the game with its file, and instances of a prefab become ordinary objects."""
    file = existing(root, path)
    names = set(inside(file, path))
    note = dict(project=str(root.resolve()), path=path, scripts={}, assets=[], bindings={})
    with Change(root) as change:
        before = dict(change.documents())
        files = deepcopy(before)
        left = {n: d for n, d in files.items() if n not in names}
        gone = {files[n]["id"] for n in names & files.keys() if isinstance(files[n], dict) and "id" in files[n]}
        if not change.broken:
            packed = True
            while packed:  # a prefab may bring instances of another one
                packed = [(o, d["objects"]) for n, d in left.items() if n.endswith((".scene.json", ".prefab.json"))
                          for o in d["objects"] if o.get("prefab") in gone]
                for item, siblings in packed:
                    unpack(files, siblings, item)
            if "assets.json" in left:
                own = Assets(root)
                note["assets"] = [e for e in left["assets.json"] if e.get("file") in names]
                lost = {e["name"] for e in note["assets"]}
                for entry in left["assets.json"]:
                    needs = lost & own.needs(entry) if entry["name"] not in lost else ()
                    check(not needs, path, f"used by the asset {entry['name']}")
                left["assets.json"][:] = [e for e in left["assets.json"] if e["name"] not in lost]
            if "studio.json" in left:
                lost = {e["name"] for e in note["assets"]}
                note["bindings"] = {k: v for k, v in before["studio.json"]["assets"].items() if v in lost}
                found = scenes.Index(root, sdk.metadata(root).get("sdk"), {**files, "assets.json": before.get("assets.json", [])})
                users = [w for i in sorted(gone | note["bindings"].keys()) for w in found.uses.get(i, ())
                         if w.partition(".json")[0] + ".json" not in names]
                check("studio.json/start" not in users, path, "the game starts with this scene")
                check(not users, path, "used by " + ", ".join(dict.fromkeys(whose(files, w) for w in users[:5])))
                for ident in note["bindings"]:
                    del left["studio.json"]["assets"][ident]
        for name, data in left.items():
            used = []
            leaves(data, lambda text, where: used.append(where) if text in names else None)
            check(not used, path, f"used by {whose(files, name + used[0])}" if used else "")
            if name == "studio.json" and isinstance(data.get("runtime"), dict) and names & (data["runtime"].get("scripts") or {}).keys():
                note["scripts"] = {k: v for k, v in data["runtime"]["scripts"].items() if k in names}
                data["runtime"]["scripts"] = {k: v for k, v in data["runtime"]["scripts"].items() if k not in names}
            if data != before[name]:
                change.write(name, data)
        change.move(file, trash / file.name)
        change.finish()
        atomic(trash / NOTE, encode(note))
    return dict(path=path, trash=trash.name)


def restore(root, name):
    """Put back what `remove` took, at its old place."""
    check(isinstance(name, str) and name and Path(name).name == name, "trash", "no such deleted file")
    folder = trash() / name
    check((folder / NOTE).is_file(), "trash", "no such deleted file")
    note = json.loads((folder / NOTE).read_bytes())
    path = note["path"]
    check(note["project"] == str(root.resolve()), "trash", "it was deleted from another project")
    parent, _, last = path.rpartition("/")
    target = place(root, parent) / last if (root / parent).is_dir() else source(root, path)
    check(not target.exists(), path, "already exists")
    with Change(root) as change:
        change.move(folder / last, target)
        files = dict(change.documents())
        taken = {e.get("name") for e in files.get("assets.json", [])}
        back = [e for e in note["assets"] if e["name"] not in taken]
        if back:
            change.write("assets.json", files.get("assets.json", []) + back)
        data = files.get("studio.json")
        if data is not None:
            names = {e["name"] for e in back}
            data["assets"] = {**{k: v for k, v in note["bindings"].items() if v in names}, **data["assets"]}
            if note["scripts"] and isinstance(data.get("runtime"), dict):
                data["runtime"]["scripts"] = {**(data["runtime"].get("scripts") or {}), **note["scripts"]}
            change.write("studio.json", data)
        change.finish()
    shutil.rmtree(folder)
    return dict(path=path)


def search(root, text, limit=200):
    """Lines of the project's text files with `text`; the case of letters does not matter."""
    check(isinstance(text, str) and 1 < len(text.strip()) <= 200 and "\n" not in text, "text", "expected 2 to 200 characters")
    wanted, found = text.casefold(), []
    for row in tree(root)["entries"]:
        file = root / row["path"]
        if row["kind"] in ("folder", "image") or not file.is_file() or file.is_symlink() or file.stat().st_size > TEXT:
            continue
        try:
            lines = file.read_bytes().decode().splitlines()
        except UnicodeDecodeError:
            continue
        for number, line in enumerate(lines, 1):
            if wanted in line.casefold():
                if len(found) == limit:
                    return dict(lines=found, more=True)
                found.append(dict(path=row["path"], line=number, text=line.strip()[:200]))
    return dict(lines=found, more=False)


def layout(files, ident, root=None):
    """A scene as the player first sees it: its objects in order, with what each one draws.

    Places of objects on the screen are relative to their anchor."""
    from . import components, space
    from .editor import place
    from .scene_preview import walk
    docs = {d["id"]: d for name, d in files.items() if name.endswith((".scene.json", ".prefab.json"))}
    check(ident in docs, "scene", f"unknown scene {ident}")
    doc, rows = docs[ident], []
    objects = {o["id"]: o for o in doc["objects"]}
    placed = {o["id"]: dict(sprites=[], tiles=[], boxes=[], texts=[], shapes=[], marks=[], anchor=None, layer=None,
                            models=[], blocks=[])
              for o in doc["objects"]}
    background, camera, light = dict(color=0, mono=0), None, None
    tables, entries = {}, {e.get("name"): e for e in files.get("assets.json", [])}

    def words(c):
        """The text as it first shows: with the numbers of the game at their start."""
        numbers = files["studio.json"].get("runtime", {}).get("values", {})
        found = plain(c)
        for name, spec in numbers.items():
            found = {k: v.replace("{" + name + "}", str(spec["start"])) for k, v in found.items()}
        return found

    def plain(c):
        if c["strings"] is None:
            return dict(en=c["text"], uk=c["text"])
        if c["strings"] not in tables:
            entry = entries[files["studio.json"]["assets"][c["strings"]]]
            tables[c["strings"]] = scenes.read(root / entry["file"])
        table = tables[c["strings"]]
        english = table["en"].get(c["text"], c["text"])
        return dict(en=english, uk=table.get("uk", {}).get(c["text"], english))

    for owner, c, x, y, anchor, at in walk(doc, docs, hidden=True):
        kind, into = c["type"], placed[owner]
        into["anchor"] = anchor
        if kind == "Sprite":
            into["sprites"].append(dict(asset=c["asset"], x=x, y=y, frame=c.get("frame", 0), flip=c.get("flip", False)))
        elif kind == "Animation":
            into["sprites"].append(dict(asset=c["clips"][0]["asset"], x=x, y=y, frame=c["clips"][0]["frames"][0],
                                        flip=c.get("flip", False)))
        elif kind == "Shape":
            into["shapes"].append({**{k: c[k] for k in ("form", "width", "height", "fill", "color", "mono")}, "x": x, "y": y})
        elif kind == "Layer":
            into["layer"] = {k: v for k, v in c.items() if k not in ("id", "type")}
        elif kind == "Background":
            background = dict(color=c["color"], mono=c["mono"])
        elif kind == "Tiles":
            into["tiles"].append(dict(asset=c["asset"], x=x, y=y, rows=components.cells(c["rows"]), solid=c["solid"]))
        elif kind == "Box":
            into["boxes"].append(dict(x=x, y=y, width=c["width"], height=c["height"], solid=c["solid"]))
        elif kind == "Model":
            into["models"].append(dict(asset=c["asset"], place=at, scale=c["scale"], shadow=c["shadow"]))
        elif kind == "Box3D":
            into["blocks"].append(dict({k: c[k] for k in ("width", "height", "depth", "x", "y", "z", "solid")}, place=at))
        elif kind == "Camera3D":
            camera = dict({k: v for k, v in c.items() if k not in ("id", "type")}, id=owner, place=at)
            into["marks"].append(kind)
        elif kind == "Light3D":
            light = {k: v for k, v in c.items() if k not in ("id", "type")}
            into["marks"].append(kind)
        elif kind == "Text":
            into["texts"].append(dict(x=x, y=y, **words(c), color=c["color"], align=c["align"]))
        elif kind in ("Camera", "Exit", "Entry", "Button", "Particles", "Fade"):
            into["marks"].append(kind)
    for into in placed.values():
        for words_at in into["texts"]:
            # Text of an object with a Box stands inside it.
            around = next((b for b in into["boxes"] if (b["x"], b["y"]) == (words_at["x"], words_at["y"])), None)
            if around:
                words_at.update(width=around["width"], height=around["height"])
    for obj in doc["objects"]:
        depth, parent, visible = 0, obj.get("parent"), obj.get("visible", True)
        while parent:
            depth, visible = depth + 1, visible and objects[parent].get("visible", True)
            parent = objects[parent].get("parent")
        x, y = place(doc["objects"], obj)
        rows.append(dict(id=obj["id"], name=obj["name"], depth=depth, x=x, y=y, visible=visible, prefab=obj.get("prefab"),
                         place=space.place(doc["objects"], obj),
                         scripts=[c["source"] for c in obj["components"] if c["type"] == "Script"], **placed[obj["id"]]))
    return dict(id=ident, name=doc["name"], background=background, camera=camera, light=light, objects=rows)
