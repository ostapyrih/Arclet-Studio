"""SDK-backed sprite conversion and disposable host preview of scene graphs."""
import base64
import hashlib
import json
from pathlib import Path
import re
import subprocess
import shutil
import sys
import tempfile

import arclet_sdk as sdk
from .editor import atomic, encode
from .scenes import check


def convert(editor, files, ident, *, header=False):
    bindings = files["studio.json"]["assets"]
    check(ident in bindings, "studio.json/assets", "unknown asset")
    entries = files["assets.json"]
    asset = next(a for a in entries if a["name"] == bindings[ident])
    palette = [a for a in entries if a["type"] == "palette"]
    manifest = [dict(p, name=f"palette{i}") for i, p in enumerate(palette)]
    manifest.append(dict(asset, name="art"))
    tools = sdk.sdk_root(editor.pin) / "sdk/tools"
    digest = hashlib.sha256(editor.pin.encode())
    for name in ("arcasset.py", "arcimage.py"):
        digest.update((tools / name).read_bytes())
    inputs = {}
    for entry in manifest:
        for key in ("file", "mono_file"):
            if key not in entry:
                continue
            path = (editor.root / entry[key]).resolve()
            check(path.is_relative_to(editor.root) and path.is_file(), "assets.json", "invalid PNG path")
            data = path.read_bytes()
            entry[key] = f"source{len(inputs)}.png"
            inputs[entry[key]] = data
            digest.update(hashlib.sha256(data).digest())
    digest.update(encode(manifest).encode())
    cache = editor.cache / "art" / (digest.hexdigest() + ".h")
    hit = cache.exists()
    if not hit:
        with tempfile.TemporaryDirectory() as work:
            folder = Path(work)
            for name, data in inputs.items():
                (folder / name).write_bytes(data)
            (folder / "assets.json").write_text(encode(manifest), encoding="utf-8")
            output = folder / "art.h"
            command = [sys.executable, "-X", "utf8", "-IB", "-c",
                       "import sys; sys.path.insert(0,sys.argv[1]); import arcasset; arcasset.build(*sys.argv[2:])",
                       tools, folder, output]
            proc = subprocess.run(command, capture_output=True, timeout=30)
            check(proc.returncode == 0, "assets.json/" + ident,
                  proc.stderr.decode(errors="replace").strip()[-400:] or "SDK conversion failed")
            atomic(cache, output.read_text(encoding="utf-8"))
    text = cache.read_text(encoding="utf-8")
    if header:
        return text
    variants = {}
    for match in re.finditer(r"ArcSprite (art\w*) = \{([^}]+)\}", text):
        name, fields = match.groups()
        w, h, depth, transparent, count, _ = fields.split(",")
        data = re.search(name + r"_data\[\] = \{([^}]+)\}", text)[1]
        variants[name] = dict(width=int(w), height=int(h), bpp=int(depth), transparent=int(transparent),
                              frames=int(count), data=base64.b64encode(bytes(map(int, data.split(",")))).decode())
    check(variants, "assets.json", "unsupported SDK sprite output")
    colors = re.findall(r"uint16_t palette\d+\[\] = \{([^}]+)\}", text)
    return dict(cached=hit, key=digest.hexdigest(), variants=variants,
                palette=[int(c, 0) for c in colors[-1].split(",")] if colors else None)


def sprites(doc, docs, x=0, y=0):
    """Each sprite with the object of `doc` that brings it, also through prefabs."""
    objects = {o["id"]: o for o in doc["objects"]}
    for obj in objects.values():
        px, py = x, y
        parent = obj
        while parent:
            for c in parent["components"]:
                if c["type"] == "Position2D":
                    px += c["x"]
                    py += c["y"]
            parent = objects.get(parent.get("parent"))
        if "prefab" in obj:
            for _, asset, sx, sy in sprites(docs[obj["prefab"]], docs, px, py):
                yield obj["id"], asset, sx, sy
        for c in obj["components"]:
            if c["type"] == "Sprite":
                yield obj["id"], c["asset"], px, py


def prepare(editor, folder, selected):
    files = editor.files
    index = editor.validate(files)
    docs = {d["id"]: d for k, d in files.items() if k.endswith((".scene.json", ".prefab.json"))}
    order = [d for d in docs if index.items[d]["kind"] == "scene"]
    check(selected in order, "scene", "unknown scene")
    if index.runtime is not None:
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
        return
    source = ['#include <arclet/arclet_2d.h>', '#include <arclet/game_ui.h>']
    art = {}
    draw = []
    transitions = []
    for i, scene in enumerate(order):
        transitions.append(f"case {i}:")
        for (origin, button), target in index.transitions.items():
            if origin == scene:
                transitions.append(f"if (arc::pressed(ARC_BTN_{button.upper()})) {{ scene={order.index(target)}; break; }}")
        transitions.append("break;")
        draw.append(f'case {i}: arc::text("{scene}", 2, 2, 7);')
        for _, ident, x, y in sprites(docs[scene], docs):
            if ident not in art:
                ns = f"art_{len(art)}"
                header = convert(editor, files, ident, header=True)
                lines = [line for line in header.splitlines() if not line.startswith("#")]
                source.extend([f"namespace {ns} {{", *lines, "}"])
                art[ident] = ns, "Image art =" in header
            symbol = art[ident][0] + "::art"
            if art[ident][1]:
                symbol = f"*(arc::monoPanel()?{symbol}.mono:{symbol}.color)"
            draw.append(f"arc::draw({symbol}, 0, {x}, {y});")
        draw.append("break;")
    source.extend(['extern "C" int game_main(const ArcSys *sys) {', 'if (arc::openCanvas()!=0) return 1;'])
    palettes = sum(a["type"] == "palette" for a in files.get("assets.json", []))
    if art and palettes:
        name = f"art_0::palette{palettes - 1}"
        source.append(f"sys->gfx->palette(0, {name}_count, {name});")
    source.extend([f"int scene={order.index(selected)};", "arc::frameRate(30);",
                   "while (arc::running()) { arc::nextFrame(); switch(scene) {", *transitions,
                   "} arc::clear(0); switch(scene) {", *draw, "} arc::endFrame(); } return 0; }"])
    (folder / "main.cpp").write_text("\n".join(source), encoding="utf-8")
    (folder / "game.json").write_text(encode(dict(sdk=editor.pin, id="scene-preview", type="native",
                                                  version="0.1.0", display=["mono", "color"])), encoding="utf-8")
