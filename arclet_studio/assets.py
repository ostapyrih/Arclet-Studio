"""Assets of the open game: import settings, the converted result and the original files."""
import base64
from copy import deepcopy
import hashlib
import json
from pathlib import Path
import re
import subprocess
import sys
import tempfile

import arclet_sdk as sdk
from . import scenes, space
from .scenes import check

FIELDS = {"palette": {}, "font": {}, "song": {}, "strings": {},
          "sprite": {"frame": list, "bpp": int, "transparent": int, "mono_file": str, "mono_threshold": int, "mono_dither": bool},
          "image": {"size": list, "fit": str, "bpp": int, "mono_file": str, "mono_size": list, "mono_fit": str,
                    "mono_threshold": int, "mono_dither": bool, "mono_colors": list},
          "tilemap": {"tiles": str},
          "texture": {"smooth": bool, "clamp": bool},
          "model": {"scale": (int, float), "materials": dict},
          "sample": {"loop": bool, "stereo": bool, "max_rate": int}}
TYPES = {".png": ("sprite", "image", "palette", "texture"), ".obj": ("model",), ".csv": ("tilemap",), ".bdf": ("font",), ".wav": ("sample",),
         ".song": ("song",)}
DRAWN = ("sprite", "image")
SYMBOL = re.compile(r"[A-Za-z_][A-Za-z0-9_]*", re.ASCII)
KEYWORDS = set("""alignas alignof and asm auto bitand bitor bool break case catch char class compl const constexpr
continue decltype default delete do double else enum explicit export extern false float for friend goto if inline int
long main mutable namespace new noexcept not nullptr operator or private protected public register return short signed
sizeof static struct switch template this throw true try typedef typeid typename union unsigned using virtual void
volatile while xor""".split())
WIDTH = {"uint8_t": 1, "int8_t": 1, "uint16_t": 2}
TOOLS = ("arcasset.py", "arcimage.py", "arcfont.py", "obj3d.py", "palette3d.py")
CONVERT = "import sys; sys.path.insert(0,sys.argv[1]); import arcasset; arcasset.build(*sys.argv[2:])"


def symbol(stem):
    name = re.sub(r"\W", "_", stem, flags=re.ASCII)
    return "_" + name if name[:1].isdigit() else name + "_" * (name in KEYWORDS)


def unused(name, taken):
    number, free = 2, name
    while free in taken:
        free, number = f"{name}_{number}", number + 1
    return free


def workspace(root):
    """Where Studio keeps what it knows about a game, outside the game."""
    return sdk.home() / "studio" / "editor" / hashlib.sha256(str(root.resolve()).encode()).hexdigest()


def inside(root, name, where="file"):
    check(isinstance(name, str) and name and "\\" not in name and not Path(name).is_absolute()
          and ".." not in Path(name).parts, where, "expected a file of the game")
    path = root / name
    check(path.is_file() and path.resolve().is_relative_to(root.resolve()), where, f"no file {name}")
    return path


def convert(root, pin, cache, manifest):
    """The header the SDK makes of `manifest` and its warnings. The game folder is not written."""
    from .editor import atomic, encode
    tools = sdk.sdk_root(pin) / "sdk/tools"
    digest = hashlib.sha256(pin.encode() + encode(manifest).encode())
    for name in TOOLS:
        digest.update((tools / name).read_bytes())
    inputs = {}
    for entry in manifest:
        for key in ("file", "mono_file"):
            if key in entry and entry[key] not in inputs:
                data = inputs[entry[key]] = inside(root, entry[key], "assets.json/" + key).read_bytes()
                digest.update(hashlib.sha256(data).digest())
    key = digest.hexdigest()
    saved = cache / "art" / (key + ".json")
    if saved.exists():
        return dict(json.loads(saved.read_text(encoding="utf-8")), key=key, cached=True)
    with tempfile.TemporaryDirectory() as work:
        folder = Path(work)
        for name, data in inputs.items():
            (folder / name).parent.mkdir(parents=True, exist_ok=True)
            (folder / name).write_bytes(data)
        manifest_file, output = folder / "assets.json", folder / ".out" / "art.h"
        check("assets.json" not in inputs, "assets.json", "cannot be an asset")
        manifest_file.write_text(encode(manifest), encoding="utf-8")
        try:
            proc = subprocess.run([sys.executable, "-X", "utf8", "-IB", "-c", CONVERT, tools, folder, output],
                                  capture_output=True, timeout=30)
        except subprocess.TimeoutExpired:
            raise ValueError("assets.json: the file is too large to convert") from None
        lines = proc.stderr.decode(errors="replace").replace(str(folder) + "\\", "").replace(
            str(folder) + "/", "").strip().splitlines()
        if proc.returncode:
            reason = lines[-1] if lines else "SDK conversion failed"
            raise ValueError("assets.json: " + reason.removeprefix("arcasset: error: ")[-400:])
        mark = "arcasset: warning: "
        result = dict(header=output.read_text(encoding="utf-8"),
                      warnings=list(dict.fromkeys(line.removeprefix(mark) for line in lines if line.startswith(mark))))
    atomic(saved, encode(result))
    return dict(result, key=key, cached=False)


def numbers(text, name):
    found = re.search(r"\b" + re.escape(name) + r"\[\] = \{([^}]*)\}", text)
    return [int(v, 0) for v in found[1].split(",") if v.strip()] if found else []


def packed(values):
    return base64.b64encode(bytes(v & 255 for v in values)).decode()


def colors(entries):
    """The assets that decide the colours of the game: its palette, or the models it is made for."""
    found = [e for e in entries if e["type"] == "palette"]
    if not found and any(e["type"] == "model" for e in entries):
        found = [e for e in entries if e["type"] in ("model", "texture")]
    return found


def palette(text, entries):
    """The colours of a game in a converted header, or None for the usual ones."""
    names = [e["name"] for e in entries if e["type"] == "palette"]
    return numbers(text, names[-1] if names else "model_palette") or None


def halves(values):
    return base64.b64encode(b"".join((v & 65535).to_bytes(2, "little") for v in values)).decode()


def table(text, name):
    """All numbers of a table of structures, one after another."""
    found = re.search(r"\b" + re.escape(name) + r"\[\] = \{(.*)\};", text)
    return [int(v, 0) for v in re.findall(r"-?\b(?:0x[0-9a-f]+|\d+)\b", found[1])] if found else []


def shape(text, name):
    """A model of a converted header: vertices as x, y, z, u, v and a normal, faces as three of them and a material."""
    vertices, faces = table(text, name + "_vertices"), table(text, name + "_faces")
    names = json.loads(re.search(rf"^// materials of {name}: (.*)$", text, re.M)[1])
    paints = re.search(rf"\b{name}_textures\[\] = \{{(.*)\}};", text)[1].split(",")
    rows = table(text, name + "_materials")
    step = len(rows) // len(names)
    materials = []
    for i, (title, paint) in enumerate(zip(names, paints)):
        color, shading, glow, back, alpha, *_ = rows[i * step:]
        materials.append(dict(name=title, color=color, shading=shading, glow=bool(glow), back=not back, alpha=alpha,
                              texture=None if paint == "nullptr" else paint.lstrip("&")))
    corners = [vertices[i::8] for i in range(3)]
    return dict(vertices=halves(vertices), faces=halves(faces), points=len(vertices) // 8, triangles=len(faces) // 4,
                materials=materials, low=[min(c) for c in corners], high=[max(c) for c in corners])


def textures(text):
    """The textures of a converted header by name."""
    return {name: dict(width=int(w), height=int(h), smooth=bool(int(flags) & 1), clamp=bool(int(flags) & 2),
                       hole=int(key) if int(flags) & 4 else None, pixels=halves(numbers(text, name + "_pixels")))
            for name, w, h, flags, key in re.findall(r"ArcTexture3 (\w+) = \{\w+, (\d+), (\d+), (\d+), (\d+)\}", text)}


def variants(text):
    """The sprites of a converted header by name."""
    result = {}
    for name, fields in re.findall(r"ArcSprite (\w+) = \{([^}]+)\}", text):
        w, h, depth, transparent, count, _ = fields.split(",")
        result[name] = dict(width=int(w), height=int(h), bpp=int(depth), transparent=int(transparent),
                            frames=int(count), data=packed(numbers(text, name + "_data")))
    return result


def describe(root, entry, manifest, converted):
    """What a client shows of one asset. `bytes` is its own data in the package."""
    name, kind, text = entry["name"], entry["type"], converted["header"]
    # Only the part of this asset: what it needs from others is counted there.
    own = re.split(r"^// (?=\w+ \w+(?: <- |$))", text, flags=re.M)
    own = next(part for part in own if part.startswith(f"{kind} {name}") and part[len(kind) + 1 + len(name)] in " \n")
    # A game for Color alone does not keep the copies for Mono.
    mono = "mono" in json.loads((root / "game.json").read_text(encoding="utf-8")).get("display", ["mono"])
    size = sum(WIDTH[t] * (body.count(",") + 1 if body else 0)
               for t, symbol, body in re.findall(r"const (u?int\d+_t) (\w+)\[\] = \{([^}]*)\}", own)
               if mono or symbol != name + "_mono_data")
    result = dict(warnings=converted["warnings"], palette=palette(text, manifest))
    if kind in DRAWN:
        found = variants(own)
        result["variants"] = dict(color=found[name + "_color"], mono=found[name + "_mono"]) if kind == "image" \
            else dict(color=found[name], mono=found[name + "_mono"])
    elif kind == "palette":
        result["palette"] = numbers(own, name)
    elif kind == "tilemap":
        cols, rows = re.search(r"ArcTilemap \w+ = \{(\d+), (\d+)", own).groups()
        result.update(columns=int(cols), rows=int(rows), cells=packed(numbers(own, name + "_map")),
                      variants=dict(color=variants(text)[entry["tiles"]]))
    elif kind == "texture":
        result["texture"] = textures(own)[name]
    elif kind == "model":
        made = result["model"] = shape(own, name)
        result["textures"] = {n: t for n, t in textures(text).items() if n in {m["texture"] for m in made["materials"]}}
        # What the console keeps of it: a vertex is 16 bytes, a face 8, a material 16 and its texture's address.
        size = made["points"] * 16 + made["triangles"] * 8 + len(made["materials"]) * 20
    elif kind == "font":
        w, h, spacing, gap, count = re.search(r"ArcFont \w+ = \{(\d+), (\d+), (\d+), (\d+), (\d+)", own).groups()
        result.update(width=int(w), height=int(h), spacing=int(spacing), lineGap=int(gap),
                      codes=numbers(own, name + "_cp"), advances=numbers(own, name + "_adv"),
                      bits=packed(numbers(own, name + "_bits")))
        check(int(count) > 0, "assets.json", "the font has no glyphs")
    elif kind == "sample":
        count, rate = map(int, re.search(r"ArcSample \w+ = \{\w+, (\d+), (\d+)", own).groups())
        values = numbers(own, name + "_pcm")
        step = max(1, len(values) // 400)
        result.update(rate=rate, seconds=round(count / rate, 3) if rate else 0,
                      peaks=[max(map(abs, values[i:i + step])) for i in range(0, len(values), step)])
    elif kind == "song":
        channels, loops, tempo, rows, loop = map(int, re.search(
            r"ArcSong \w+ = \{(\d+), (\d+), (\d+), (\d+), (\d+)", own).groups())
        result.update(channels=channels, rows=rows, seconds=round(rows * tempo / 1000, 3), loop=loop if loops else None)
    else:
        table = json.loads((root / entry["file"]).read_text(encoding="utf-8"))
        result["strings"] = [dict(key=k, en=v, uk=table.get("uk", {}).get(k)) for k, v in table["en"].items()]
        values = json.loads("[" + re.search(r"_text\[\] = \{(.*?)\n?\s*\};\n", own, re.S)[1] + "]")
        size = sum(len(v.encode()) + 5 for v in values)  # the text, its end and its pointer
    return dict(result, bytes=size)


class Assets:
    """`editor` is the scene editor of the game, or None in a game of plain code."""

    def __init__(self, root, editor=None):
        self.root, self.editor = root, editor
        self.pin = sdk.metadata(root)["sdk"]
        self.cache = workspace(root)
        self.file = root / "assets.json"
        if editor is not None:
            self.entries = deepcopy(editor.files.get("assets.json", []))
        else:
            self.entries = scenes.read(self.file) if self.file.exists() else []
        scenes.listed(self.entries)

    def find(self, name):
        found = next((i for i, e in enumerate(self.entries) if e.get("name") == name), None)
        check(found is not None, "assets.json", f"no asset {name}")
        return found

    # The manifest

    def validate(self, entry, replaced=None):
        check(isinstance(entry, dict) and entry.get("type") in FIELDS, "type", "unknown asset type")
        name = entry.get("name")
        check(isinstance(name, str) and SYMBOL.fullmatch(name) and name not in KEYWORDS,
              "name", "use Latin letters, digits and _; a C++ word is not a name")
        check(name == replaced or name not in {e.get("name") for e in self.entries}, "name", f"{name} already exists")
        inside(self.root, entry.get("file"))
        fields = FIELDS[entry["type"]]
        for key, value in entry.items():
            if key not in ("type", "name", "file"):
                check(key in fields, key, f"not a setting of a {entry['type']}")
                wanted = fields[key] if isinstance(fields[key], tuple) else (fields[key],)
                check(type(value) in wanted, key, "invalid value")
        for key in ("frame", "size", "mono_size"):
            if key in entry:
                check(len(entry[key]) == 2 and all(type(n) is int and 1 <= n <= 4096 for n in entry[key]),
                      key, "expected width and height")
        if entry["type"] == "sprite":
            depth = entry.get("bpp", 4)
            check(depth in (4, 8), "bpp", "expected 4 or 8")
            check(0 <= entry.get("transparent", 0) < 1 << depth or depth == 8 and entry["transparent"] == 255,
                  "transparent", f"expected 0 to {(1 << depth) - 1}")
        if entry["type"] == "model":
            check(0 < entry.get("scale", 1) <= 10000, "scale", "expected a number above 0, up to 10000")
        if entry["type"] == "sample":
            check(1000 <= entry.get("max_rate", 11025) <= 48000, "max_rate", "expected 1000 to 48000")

    def needs(self, entry):
        """Names of the assets that must stand before this one."""
        if entry["type"] == "tilemap":
            return {entry.get("tiles")}
        if entry["type"] == "model":
            given = entry.get("materials", {}).values()
            return {m["texture"] for m in given if isinstance(m, dict) and m.get("texture")}
        if entry["type"] == "song":
            text = inside(self.root, entry["file"]).read_text(encoding="utf-8")
            return set(re.findall(r"^\s*sample\s+\d+\s+(\w+)", text, re.M))
        return set()

    def changed(self, entry, replaced=None):
        """The list of assets with this one added, or in place of `replaced`."""
        self.validate(entry, replaced)
        entries = deepcopy(self.entries)
        at = len(entries)
        if replaced is not None:
            at = self.find(replaced)
            entries[at] = entry
            for other in entries:
                if other.get("type") == "tilemap" and other.get("tiles") == replaced:
                    other["tiles"] = entry["name"]
                for material in other.get("materials", {}).values() if other.get("type") == "model" else ():
                    if material.get("texture") == replaced:
                        material["texture"] = entry["name"]
        else:
            entries.append(entry)
        needs = self.needs(entry)
        if any(e["name"] in needs for e in entries[at + 1:]):
            entries.append(entries.pop(at))
        return entries

    def convert(self, entry, entries=None):
        entries = self.entries if entries is None else entries
        needs = self.needs(entry)
        painted = colors(entries) if entry["type"] in (*DRAWN, "tilemap", "model", "texture") else []
        manifest = [e for e in entries if e is entry or e in painted or e["name"] in needs]
        if entry["type"] == "tilemap":
            check(entry.get("tiles") in {e["name"] for e in manifest if e["type"] == "sprite"},
                  "tiles", "choose the sprite with the tiles")
        return describe(self.root, entry, manifest, convert(self.root, self.pin, self.cache, manifest))

    def preview(self, entry, name=None):
        """The result of settings that are not saved yet."""
        entries = self.changed(entry, name)
        return self.convert(next(e for e in entries if e["name"] == entry["name"]), entries)

    def listen(self, name, entry=None, volume=None, pan=0):
        """A WAV file with what the console plays: the asset `name`, or settings of it that are not saved yet."""
        from . import listen
        entries = self.entries if entry is None else self.changed(entry, name)
        entry = entry or entries[self.find(name)]
        check(entry["type"] in ("sample", "song"), "type", "only a sound or a song can be heard")
        song = entry["type"] == "song"
        volume = (15 if song else 12) if volume is None else volume
        check(type(volume) is int and 0 <= volume <= 15, "volume", "expected 0 to 15")
        check(type(pan) is int and -100 <= pan <= 100, "pan", "expected -100 to 100")
        result = self.convert(entry, entries)
        seconds = result["seconds"]
        if song and result["loop"] is not None:
            seconds = max(seconds, 10)
        elif entry.get("loop"):
            seconds = max(seconds, 3)
        manifest = [e for e in entries if e["name"] == entry["name"] or e["name"] in self.needs(entry)]
        inputs = {e["file"]: inside(self.root, e["file"]).read_bytes() for e in manifest}
        return str(listen.record(self.pin, self.cache / "sound", inputs, manifest, entry,
                                 seconds, volume, pan))

    def write(self, entries, name=None, renamed=None):
        """Save the list; `name` is now called `renamed`, or is new, or is gone."""
        from .editor import atomic, encode
        if self.editor is None:
            atomic(self.file, encode(entries))
        else:
            from .files import edit
            check(not self.editor.dirty(), "scenes", "save or discard the scene changes first")
            edit(self.editor, dict(op="assets", id=renamed or name, entries=entries, name=name, renamed=renamed))
        self.entries = entries

    def apply(self, entry, name=None):
        result = self.preview(entry, name)
        self.write(self.changed(entry, name), name, entry["name"])
        return result

    def remove(self, name):
        entries = deepcopy(self.entries)
        del entries[self.find(name)]
        for other in entries:
            check(name not in self.needs(other), name, f"used by {other['name']}")
        self.write(entries, name)

    def propose(self, path):
        """The usual settings for a file, or None when it needs a choice or is not an asset."""
        file = inside(self.root, path)
        entry = dict(type=self.types(path)[0], file=path) if self.types(path) else None
        if entry is None:
            return None
        entry["name"] = unused(symbol(file.name.split(".")[0]), {e.get("name") for e in self.entries})
        if entry["type"] == "tilemap":
            sprites = [e for e in self.entries if e["type"] == "sprite"]
            cut = [e for e in sprites if "frame" in e] if len(sprites) > 1 else sprites
            if len(cut) != 1:
                return None
            entry["tiles"] = cut[0]["name"]
        if entry["type"] == "model":
            found = space.read(file)
            entry["scale"] = space.fitting(found["size"])
            entry["materials"] = {name: {} for name in found["materials"]}
        if entry["type"] == "sprite":
            entry["bpp"] = 4
            # A visible colour must not become a hole: take the first free index.
            for index in range(16):
                entry["transparent"] = index
                if not any("transparent index" in w for w in self.preview(entry)["warnings"]):
                    break
            else:
                entry["transparent"] = 0
        return entry

    def types(self, path):
        """What a file can be in the game."""
        suffix = Path(path).suffix.lower()
        if suffix in TYPES:
            return list(TYPES[suffix])
        if suffix in (".json", ".txt") and path not in ("assets.json", "game.json", "studio.json"):
            try:
                text = inside(self.root, path).read_text(encoding="utf-8")
                if suffix == ".txt":
                    return ["font"] if re.search(r"^font \S+ \d+ \d+", text, re.M) else []
                data = json.loads(text)
                return ["strings"] if isinstance(data, dict) and isinstance(data.get("en"), dict) else []
            except (ValueError, UnicodeError):
                pass
        return []

    def inspect(self, path):
        file = inside(self.root, path)
        rows = []
        bound = {}
        if self.editor is not None:
            bound = {name: ident for ident, name in self.editor.files["studio.json"]["assets"].items()}
        for entry in self.entries:
            if path not in (entry.get("file"), entry.get("mono_file")):
                continue
            row = dict(entry=entry, id=bound.get(entry.get("name")))
            try:
                row["result"] = self.convert(entry)
            except (ValueError, KeyError, OSError) as error:
                row["error"] = str(error)
            rows.append(row)
        result = dict(path=path, assets=rows, types=self.types(path), original=self.original(path),
                      sprites=[e["name"] for e in self.entries if e.get("type") == "sprite"],
                      textures=[e["name"] for e in self.entries if e.get("type") == "texture"])
        if file.suffix.lower() == ".png":
            head = file.read_bytes()[:24]
            if head[:8] == b"\x89PNG\r\n\x1a\n" and len(head) == 24:
                result["size"] = [int.from_bytes(head[16:20], "big"), int.from_bytes(head[20:24], "big")]
        return result

    # The files the player's computer has outside the game

    def remember(self, path, source):
        from .editor import atomic, encode
        rows = {p: r for p, r in originals(self.root).items() if (self.root / p).is_file()}
        rows[path] = dict(source=str(source), sha256=digest(self.root / path))
        atomic(self.cache / "originals.json", encode(rows))

    def original(self, path):
        """Where an imported file came from, and whether either side changed since."""
        row = originals(self.root).get(path)
        if row is None:
            return None
        source = Path(row["source"])
        return dict(source=row["source"], missing=not source.is_file(),
                    changed=source.is_file() and digest(source) != row["sha256"],
                    edited=digest(self.root / path) != row["sha256"])

    def reimport(self, path):
        """Take the original again. The game keeps its file when the new one does not convert."""
        file, state = inside(self.root, path), self.original(path)
        check(state is not None and not state["missing"], path, "the original file is not there")
        before = file.read_bytes()
        file.write_bytes(Path(state["source"]).read_bytes())
        try:
            for entry in self.entries:
                if path in (entry.get("file"), entry.get("mono_file")):
                    self.convert(entry)
        except BaseException:
            file.write_bytes(before)
            raise
        self.remember(path, state["source"])
        return self.inspect(path)


def originals(root):
    """Where the imported files of a game came from: {path: {source, sha256}}."""
    try:
        rows = json.loads((workspace(root) / "originals.json").read_text(encoding="utf-8"))
        return rows if isinstance(rows, dict) else {}
    except (OSError, ValueError):
        return {}


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()
