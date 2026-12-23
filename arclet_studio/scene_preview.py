"""SDK-backed sprite conversion and disposable host preview of scene graphs."""
from pathlib import Path
import shutil

import arclet_sdk as sdk
from . import components
from . import assets, space
from .editor import encode
from .scenes import check


def convert(editor, files, ident, *, header=False):
    bindings = files["studio.json"]["assets"]
    check(ident in bindings, "studio.json/assets", "unknown asset")
    entries = files["assets.json"]
    asset = next(a for a in entries if a["name"] == bindings[ident])
    painted = [e for e in assets.colors(entries) if e is not asset]
    if asset["type"] == "model":
        needs = {m.get("texture") for m in asset.get("materials", {}).values()}
        painted += [e for e in entries if e["name"] in needs and e not in painted]
    # The sprite gets a name that the assets with the colours do not have.
    name = assets.unused("art", {e["name"] for e in painted})
    manifest = [*painted, dict(asset, name=name)]
    converted = assets.convert(editor.root, editor.pin, editor.cache, manifest)
    text = converted["header"]
    if header:
        return text
    result = dict(cached=converted["cached"], key=converted["key"], palette=assets.palette(text, manifest))
    if asset["type"] == "model":
        return dict(result, variants={}, model=assets.shape(text, name), textures=assets.textures(text))
    variants = assets.variants(text)
    check(variants, "assets.json", "unsupported SDK sprite output")
    return dict(result, variants=variants)


def walk(doc, docs, x=0, y=0, hidden=False, anchor=None, overrides=None, around=None):
    """Every component with the object of `doc` that brings it, also through prefabs:
    (object, component, x, y, anchor, place in 3D or None). Places include the parents.

    With `hidden` also those of the hidden objects of `doc` itself."""
    objects = {o["id"]: o for o in doc["objects"]}
    for obj in objects.values():
        px, py, screen, chain = x, y, anchor, []
        parent, visible = obj, True
        while parent:
            visible = visible and parent.get("visible", True)
            for c in parent["components"]:
                if c["type"] == "Position2D":
                    px += c["x"]
                    py += c["y"]
                elif c["type"] == "Screen":
                    screen = c["anchor"]
                elif c["type"] == "Position3D":
                    chain.append(space.of(c))
            parent = objects.get(parent.get("parent"))
        if not visible and not hidden:
            continue
        at = around
        for spot in reversed(chain):
            at = space.nested(at, spot)
        if "prefab" in obj:
            for _, *found in walk(docs[obj["prefab"]], docs, px, py, anchor=screen, overrides=obj.get("overrides"), around=at):
                yield obj["id"], *found
        for c in obj["components"]:
            if components.unfit(c):
                continue
            changed = (overrides or {}).get(c["id"], {})
            yield obj["id"], c if c["type"] == "Script" else dict(c, **changed), px, py, screen, at


def prepare(editor, folder, selected):
    files = editor.files
    index = editor.validate(files)
    docs = {d["id"]: d for k, d in files.items() if k.endswith((".scene.json", ".prefab.json"))}
    order = [d for d in docs if index.items[d]["kind"] == "scene"]
    check(selected in order, "scene", "unknown scene")
    check((sdk.sdk_root(editor.pin) / "sdk/tools/scene_build.py").is_file(),
          "studio.json/runtime", "selected SDK lacks scene compiler")
    # Use the same compiler as a normal build, changing only the draft start.
    ignored = {"build", ".git", ".pio", ".venv", "__pycache__", "scenes", "prefabs"}
    def skip(directory, names):
        return [n for n in names if (Path(directory) == editor.root and n in ignored)
                or (Path(directory) / n).is_symlink() or n.endswith(".key")]
    shutil.copytree(editor.root, folder, ignore=skip, dirs_exist_ok=True)
    for name, value in files.items():
        if name == "studio.json":
            value = dict(value, start=selected)
        path = folder / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(encode(value), encoding="utf-8")
