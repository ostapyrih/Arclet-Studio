"""The Project tree: what an open game holds, and new folders, scenes, scripts and assets."""
import base64
from copy import deepcopy
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import tempfile

import arclet_sdk as sdk
from . import scenes
from .assets import Assets, digest, originals, symbol, unused, workspace
from .editor import atomic, clone, encode, unpack
from .scenes import check

# The rules of arclet_sdk.bundle: what is not listed is not a source of the game.
SKIP_TOP = {"build", "dist", "studio"}
# Studio keeps these: the window has pages for what they hold.
FIXED = ("game.json", "studio.json", "assets.json")
# SHA-256 of the guides that earlier versions wrote.
GUIDES = {"396a0846a8c2b9440c1866ab6ed86cd0492cd8f4137c78be758a6a958eb09952",
          "9c19530339d03f26c2cf8fa612f4f1a7e350f0e7334546ab4568d5463b40cdec",
          "f70ac7cd4d986fefc460aa30a147e920c4a5eb6e2cdb17866283e84654af6574",
          "9ace974186086f7c989ec8e36f9b561b04a2066dcbc608f9c6e04a93d34ed416"}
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
            if entry.name.startswith(".") or entry.is_symlink() or folder == root and entry.name in FIXED:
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


def write(root, path, text=None, data=None, was=None, create=False):
    """Create or replace one file, all of it or nothing.

    `was` is the text the change began from: a file that says something else now, or is gone, stays as it is.
    `create` makes a new file only."""
    check(isinstance(text, str) != isinstance(data, str), "file", "expected text or base64 data")
    file = source(root, path)
    check(path not in ("studio.json", "assets.json") and kind(file.name) not in ("scene", "prefab"),
          path, "change scenes and assets in the editor")
    body = text.encode() if data is None else base64.b64decode(data, validate=True)
    check(len(body) <= FILE_LIMIT, path, "larger than 4 MiB")
    if path == "game.json":
        from . import projects
        projects.validate(root, json.loads(body))
    check(was is None or isinstance(was, str) and not create, "was", "expected the text of a file that exists")
    if not file.exists():
        check(was is None, path, "was deleted outside this editor")
        fresh(file.parent, file.name)
    with tempfile.NamedTemporaryFile(dir=file.parent, prefix=".arclet-", delete=False) as out:
        temp = Path(out.name)
        out.write(body)
    try:
        temp.chmod(file.stat().st_mode & 0o777 if file.exists() else 0o644)
        # The last look is right before the file changes.
        check(not create or not file.exists(), path, "already exists")
        if was is not None:
            check(file.exists(), path, "was deleted outside this editor")
            check(file.read_bytes().removeprefix(b"\xef\xbb\xbf") == was.encode(), path, "was changed outside this editor")
        temp.replace(file)
    finally:
        temp.unlink(missing_ok=True)
    return dict(path=path, bytes=len(body))


def owned(path):
    """Files that Studio keeps: people change them in its window, agents with its tools."""
    return path in FIXED or kind(path) in ("scene", "prefab")


def stale(root):
    """Whether AGENTS.md is still the text of an earlier Studio, which nobody has changed."""
    file = root / "AGENTS.md"
    return (file.is_file() and not file.is_symlink()
            and hashlib.sha256(file.read_bytes().replace(b"\r\n", b"\n")).hexdigest() in GUIDES)


def guide(root):
    """What an agent reads first when it opens the folder, with or without the MCP server."""
    made, here = [], Path(__file__).parent / "guides"
    for name, text in (("AGENTS.md", (here / "AGENTS.md").read_text(encoding="utf-8")), ("CLAUDE.md", "@AGENTS.md\n"),
                       (".claude/settings.json", (here / "claude.json").read_text(encoding="utf-8"))):
        file = root / name
        if file.is_symlink() or file.parent.is_symlink():
            continue
        # A guide that Studio wrote is brought up to date; a changed one belongs to the author.
        if not file.exists() or name == "AGENTS.md" and stale(root):
            file.parent.mkdir(exist_ok=True)
            file.write_text(text, encoding="utf-8", newline="\n")
            made.append(name)
    return dict(created=made)


def docs(root, name=None):
    """The guides of the SDK this game is pinned to: their list, or one of them."""
    folder = sdk.sdk_root(sdk.metadata(root).get("sdk")) / "sdk/docs/en"
    names = sorted(p.stem for p in folder.glob("*.md"))
    if name is None:
        return dict(guides=names)
    check(name in names, "name", "expected one of " + ", ".join(names))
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
        self.root, self.moves, self.texts, self.made, self.new = root, [], {}, [], []
        self.broken = scenes.use(root)[1]

    def documents(self):
        names = [n for n in FIXED if (self.root / n).is_file()]
        for name in [*names, *(p.relative_to(self.root).as_posix() for p, _ in scenes.paths(self.root))]:
            yield name, scenes.read(self.root / name)

    def write(self, name, data):
        self.replace(name, encode(data))

    def replace(self, name, text):
        if (self.root / name).exists():
            self.texts.setdefault(name, (self.root / name).read_bytes())
        else:
            self.new.append(self.root / name)
        atomic(self.root / name, text)

    def create(self, target, body):
        self.new.append(target)
        target.write_bytes(body)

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
        for file in self.new:
            file.unlink(missing_ok=True)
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


def several(path):
    """One path, or several at once. What is inside a chosen folder goes with it."""
    paths = [path] if isinstance(path, str) else path
    check(isinstance(paths, list) and 0 < len(paths) <= LIMIT and all(isinstance(p, str) for p in paths),
          "path", "expected a path in the project")
    return [p for p in dict.fromkeys(paths) if not any(p != q and p.startswith(q + "/") for q in paths)]


def landing(root, path, to):
    """Where an entry goes: its file now, its place then, and the files that move with it."""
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
    elif target.parent != file.parent or name.casefold() != file.name.casefold():
        fresh(target.parent, name)
    names = {old: to + old[len(path):] for old in inside(file, path)}
    for old, new in names.items():
        home = dict(scene="scenes", prefab="prefabs").get(kind(old))
        check(not home or new.startswith(home + "/"), "to", f"{home} belong to the {home} folder")
    return file, target, names


def move(root, path, to):
    """Rename or move files and folders. Scenes, assets and the Store page follow them."""
    paths, goals = several(path), [to] if isinstance(to, str) else to
    check(isinstance(goals, list) and len(goals) == len(paths) and isinstance(path, str) == isinstance(to, str)
          and (isinstance(path, str) or len(path) == len(paths)),
          "to", "expected a new path for each file")
    check(all(isinstance(g, str) for g in goals) and len({g.casefold() for g in goals}) == len(goals),
          "to", "two files cannot have one name")
    ways = [landing(root, one, goal) for one, goal in zip(paths, goals)]
    names = {old: new for *_, some in ways for old, new in some.items()}
    imported = originals(root)
    with Change(root) as change:
        for name, data in list(change.documents()):
            made = leaves(data, lambda text, _: names.get(text, text))
            if name == "studio.json" and isinstance(made.get("runtime"), dict) and isinstance(made["runtime"].get("scripts"), dict):
                made["runtime"]["scripts"] = {names.get(k, k): v for k, v in made["runtime"]["scripts"].items()}
            if made != data:
                change.write(name, made)
        for file, target, _ in ways:
            change.move(file, target)
        change.finish()
    if imported.keys() & names.keys():
        atomic(workspace(root) / "originals.json", encode({names.get(k, k): v for k, v in imported.items()}))
    return dict(path=to)


def following(name, taken):
    """The next free name of a copy: hero, hero_2, hero_3."""
    base = re.sub(r"_\d+$", "", name)
    number = 2
    while f"{base}_{number}".casefold() in taken:
        number += 1
    return f"{base}_{number}"


def duplicate(root, path):
    """Copies of files next to them, with names and IDs of their own: a scene, a prefab, a script or an asset."""
    made = []
    with Change(root) as change:
        check(not change.broken, "scenes", "repair the scenes first")
        files = dict(change.documents())
        before = deepcopy(files)
        studio, assets = files.get("studio.json"), files.get("assets.json", [])
        ids = {i.casefold() for i in scenes.index(root).items} if studio is not None else set()
        for one in several(path):
            file = existing(root, one)
            check(file.is_file(), one, "a folder cannot be duplicated")
            stem, dot, rest = file.name.partition(".")
            target = file.parent / (following(stem, {p.name.partition(".")[0].casefold() for p in file.parent.iterdir()}) + dot + rest)
            new = target.relative_to(root).as_posix()
            made.append(new)
            if one in before:
                doc = before[one]
                ident = following(doc["id"], ids)
                ids.add(ident.casefold())
                titles = {d["name"].casefold() for n, d in files.items() if n.endswith((".scene.json", ".prefab.json"))}
                number = 2
                while f"{doc['name']} {number}".casefold() in titles:
                    number += 1
                files[new] = dict(doc, id=ident, name=f"{doc['name']} {number}", objects=clone(before, doc["objects"]))
                continue
            text = file.read_bytes()
            spec = studio["runtime"].get("scripts", {}).get(one) if studio is not None else None
            if spec is not None:
                taken = {s["type"].casefold() for s in studio["runtime"]["scripts"].values()}
                name = following(spec["type"], taken)
                text = re.sub(rf"\bgame_scripts::{spec['type']}\b", f"game_scripts::{name}", text.decode()).encode()
                studio["runtime"]["scripts"][new] = dict(deepcopy(spec), type=name)
            for entry in [e for e in assets if e.get("file") == one]:
                name = following(entry["name"], {e["name"].casefold() for e in assets})
                assets.insert(assets.index(entry) + 1, dict(deepcopy(entry), name=name, file=new))
                for ident in [i for i, n in studio["assets"].items() if n == entry["name"]] if studio is not None else ():
                    ident = following(ident, ids)
                    ids.add(ident.casefold())
                    studio["assets"][ident] = name
            change.create(target, text)
        for name, data in files.items():
            if data != before.get(name):
                change.write(name, data)
        change.finish()
    return dict(path=made)


def whose(files, where):
    """A place in the documents in the words of a person: "Hero in Level 1"."""
    path, _, rest = where.partition(".json")
    doc, match = files.get(path + ".json"), re.match(r"/objects/(\d+)", rest)
    return f"{doc['objects'][int(match[1])]['name']} in {doc['name']}" if match else where


def blame(paths, assets, names):
    """Which of the chosen paths holds the file of one of these assets."""
    file = next((e["file"] for e in assets if e["name"] in names), paths[0])
    return next((p for p in paths if file == p or file.startswith(p + "/")), paths[0])


def remove(root, path, trash):
    """Take files and folders out of the game. They go to `trash`; what the game still uses stays.

    An asset leaves the game with its file, and instances of a prefab become ordinary objects."""
    paths = several(path)
    found_files = {one: existing(root, one) for one in paths}
    names = {name for one, file in found_files.items() for name in inside(file, one)}
    note = dict(project=str(root.resolve()), path=path, paths=paths, scripts={}, assets=[], bindings={})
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
                    check(not needs, blame(paths, note["assets"], needs), f"used by the asset {entry['name']}")
                left["assets.json"][:] = [e for e in left["assets.json"] if e["name"] not in lost]
            if "studio.json" in left:
                lost = {e["name"] for e in note["assets"]}
                note["bindings"] = {k: v for k, v in before["studio.json"]["assets"].items() if v in lost}
                found = scenes.Index(root, sdk.metadata(root).get("sdk"), {**files, "assets.json": before.get("assets.json", [])})
                users = [w for i in sorted(gone | note["bindings"].keys()) for w in found.uses.get(i, ())
                         if w.partition(".json")[0] + ".json" not in names]
                check("studio.json/start" not in users, paths[0], "the game starts with this scene")
                check(not users, paths[0], "used by " + ", ".join(dict.fromkeys(whose(files, w) for w in users[:5])))
                for ident in note["bindings"]:
                    del left["studio.json"]["assets"][ident]
        for name, data in left.items():
            used = []
            leaves(data, lambda text, where: used.append(where) if text in names else None)
            check(not used, paths[0], f"used by {whose(files, name + used[0])}" if used else "")
            if name == "studio.json" and isinstance(data.get("runtime"), dict) and names & (data["runtime"].get("scripts") or {}).keys():
                note["scripts"] = {k: v for k, v in data["runtime"]["scripts"].items() if k in names}
                data["runtime"]["scripts"] = {k: v for k, v in data["runtime"]["scripts"].items() if k not in names}
            if data != before[name]:
                change.write(name, data)
        # What the documents were and became: putting the files back at once undoes all of it.
        note["texts"] = {n: [body.decode(), (root / n).read_bytes().decode()] for n, body in change.texts.items()}
        for number, file in enumerate(found_files.values()):
            change.move(file, trash / str(number) / file.name)
        change.finish()
        atomic(trash / NOTE, encode(note))
    return dict(path=path, trash=trash.name)


def restore(root, name):
    """Put back what `remove` took, at its old place."""
    check(isinstance(name, str) and name and Path(name).name == name, "trash", "no such deleted file")
    folder = trash() / name
    check((folder / NOTE).is_file(), "trash", "no such deleted file")
    note = json.loads((folder / NOTE).read_bytes())
    check(note["project"] == str(root.resolve()), "trash", "it was deleted from another project")
    ways = []
    for number, path in enumerate(note["paths"]):
        parent, _, last = path.rpartition("/")
        target = place(root, parent) / last if (root / parent).is_dir() else source(root, path)
        check(not target.exists(), path, "already exists")
        ways.append((folder / str(number) / last, target))
    with Change(root) as change:
        for file, target in ways:
            change.move(file, target)
        same = set()
        for name, (before, after) in note["texts"].items():
            if (root / name).is_file() and (root / name).read_bytes().decode() == after:
                change.replace(name, before)
                same.add(name)
        files = dict(change.documents())
        taken = {e.get("name") for e in files.get("assets.json", [])}
        back = [e for e in note["assets"] if e["name"] not in taken]
        if back:
            change.write("assets.json", files.get("assets.json", []) + back)
        data = files.get("studio.json")
        if data is not None and "studio.json" not in same:
            names = {e["name"] for e in note["assets"] if e in back or e in files.get("assets.json", [])}
            data["assets"] = {**{k: v for k, v in note["bindings"].items() if v in names}, **data["assets"]}
            if note["scripts"] and isinstance(data.get("runtime"), dict):
                data["runtime"]["scripts"] = {**(data["runtime"].get("scripts") or {}), **note["scripts"]}
            change.write("studio.json", data)
        change.finish()
    shutil.rmtree(folder)
    return dict(path=note["path"])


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
        if owned(row["path"]):
            # Of a scene, the names and the texts, not how they are written down.
            lines = [m[1] if (m := re.fullmatch(r'\s*"(?:name|text)": "(.*)",?', line)) else "" for line in lines]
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
    background, camera, light, cameras = dict(color=0, mono=0), None, None, []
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
        if not c.get("enabled", True):
            continue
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
            if camera is None or c.get("first"):
                camera = dict({k: v for k, v in c.items() if k not in ("id", "type")}, id=owner, place=at)
            cameras.append(dict(id=owner, space=True, first=c.get("first", False), horizon=c["horizon"]))
            into["marks"].append(kind)
        elif kind == "Light3D":
            light = {k: v for k, v in c.items() if k not in ("id", "type")}
            into["marks"].append(kind)
        elif kind == "Text":
            into["texts"].append(dict(x=x, y=y, **words(c), color=c["color"], align=c["align"]))
        elif kind in ("Camera", "Button", "Particles", "Fade", "Event"):
            into["marks"].append(kind)
            if kind == "Camera":
                cameras.append(dict(id=owner, space=False, first=c.get("first", False)))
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
    return dict(id=ident, name=doc["name"], background=background, camera=camera, light=light, cameras=cameras, objects=rows)
