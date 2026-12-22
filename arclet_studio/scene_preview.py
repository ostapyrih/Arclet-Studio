"""SDK-backed sprite conversion and disposable host preview of scene graphs."""
from pathlib import Path
import shutil

import arclet_sdk as sdk
from . import assets
from .editor import encode
from .scenes import check


def convert(editor, files, ident, *, header=False):
    bindings = files["studio.json"]["assets"]
    check(ident in bindings, "studio.json/assets", "unknown asset")
    entries = files["assets.json"]
    asset = next(a for a in entries if a["name"] == bindings[ident])
    palette = [a for a in entries if a["type"] == "palette"]
    manifest = [dict(p, name=f"palette{i}") for i, p in enumerate(palette)]
    manifest.append(dict(asset, name="art"))
    converted = assets.convert(editor.root, editor.pin, editor.cache, manifest)
    text = converted["header"]
    if header:
        return text
    variants = assets.variants(text)
    check(variants, "assets.json", "unsupported SDK sprite output")
    return dict(cached=converted["cached"], key=converted["key"], variants=variants,
                palette=assets.numbers(text, f"palette{len(palette) - 1}") if palette else None)


def walk(doc, docs, x=0, y=0, hidden=False, anchor=None, overrides=None):
    """Every component with the object of `doc` that brings it, also through prefabs:
    (object, component, x, y, anchor). x and y include the parents.

    With `hidden` also those of the hidden objects of `doc` itself."""
    objects = {o["id"]: o for o in doc["objects"]}
    for obj in objects.values():
        px, py, screen = x, y, anchor
        parent, visible = obj, True
        while parent:
            visible = visible and parent.get("visible", True)
            for c in parent["components"]:
                if c["type"] == "Position2D":
                    px += c["x"]
                    py += c["y"]
                elif c["type"] == "Screen":
                    screen = c["anchor"]
            parent = objects.get(parent.get("parent"))
        if not visible and not hidden:
            continue
        if "prefab" in obj:
            for _, *found in walk(docs[obj["prefab"]], docs, px, py, anchor=screen, overrides=obj.get("overrides")):
                yield obj["id"], *found
        for c in obj["components"]:
            changed = (overrides or {}).get(c["id"], {})
            yield obj["id"], c if c["type"] == "Script" else dict(c, **changed), px, py, screen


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
