"""What the code editor suggests: the functions and types of the pinned SDK and of this game."""
from functools import lru_cache
import re

import arclet_sdk as sdk
from . import scenes

HEADERS = ("sdk/include/arclet/arclet.h", "sdk/include/arclet/scene.h", "sdk/include/arclet/arclet_2d.h",
           "sdk/include/arclet/game_ui.h", "engine/include/arclet/system_api.h")
SPACES = re.compile(r"^(?:inline )?namespace ([\w:]+) \{|^\} *// *namespace|^\}(?=\s*$)")
FUNCTION = re.compile(r"^(?:template ?<[^>]*> ?)?(?:static |inline |constexpr |explicit |friend |ARCLET_INPUT_INLINE )*"
                      r"((?:const )?[\w:]+(?:<[^>]*>)?(?: ?[*&])* ?)(~?\w+)\((.*?)\)(?: const)?(?: \{.*| *[;{:].*|$)")
TYPE = re.compile(r"^(?:template ?<[^>]*> ?)?(?:typedef )?(struct|class|enum class|enum) (\w+)[^;]*\{")
MACRO = re.compile(r"\b(ARC_[A-Z0-9_]+)\b *(?:=|,|\}|$)")
MEMBER = re.compile(r"^((?:const )?[\w:]+(?: ?\*)?) ?((?:\*?\w+(?: = [^,;]+)?(?:, )?)+);")
# How World runs a scene; a script has no use for these.
INNER = {"World": {"at", "enter", "fresh", "solidTile", "show", "advance", "anchor", "words", "write", "selectable", "navigate",
                   "destroy", "unload", "activate", "load", "meet", "meeting", "part", "forget", "paint", "picture", "figure", "over",
                   "frame", "levels", "count", "spare", "capacity", "pending", "nextCarry", "nextArrival", "leaving", "travel",
                   "fall", "follow", "along", "bear", "grow", "seen", "fire", "act", "fly", "shutter", "glide", "lag", "shudder",
                   "prepare", "drop", "lose", "touchable", "run", "passes", "pack", "mix", "begin", "names", "numbers", "named", "kept"},
         "Actor": {"field", "number", "active", "created", "image", "touching", "last_x", "last_y", "step", "clock", "held", "seen",
                   "own", "running"}}
WORDS = {"return", "if", "for", "while", "switch", "else", "do", "case", "new", "delete", "sizeof"}


def comment(lines, at, line):
    """The words about a line: at its end, or in the comment above it."""
    _, mark, tail = line.partition("//")
    if mark:
        return tail.strip()
    if found := re.search(r"/\* (.*?) \*/", line):
        return found[1]
    above = []
    while at > 0 and lines[at - 1].strip().startswith("//"):
        at -= 1
        above.insert(0, lines[at].strip().removeprefix("//").strip())
    return " ".join(above)


def scan(text, short):
    """Declarations of a header by a line scan: enough for hints, no C++ parser."""
    lines, rows = text.splitlines(), []
    space, holder, depth = [], [], 0
    for i, line in enumerate(lines):
        body = re.sub(r'"(?:\\.|[^"\\])*"|\'(?:\\.|[^\'\\])\'', '""', re.sub(r"//.*|/\*.*?\*/", "", line)).strip()
        if found := re.match(r"(?:inline )?namespace ([\w:]+) \{", body):
            space.append((found[1], depth))
        top = depth - len(space)
        inside = holder[-1] if holder else None
        if inside and depth == inside[1] + 1 or not inside and top == 0:
            where = "::".join(s for s, _ in space)
            if found := TYPE.match(body):
                holder.append((found[2], depth))
                rows.append(dict(name=found[2], kind="type", space=where, about=comment(lines, i, line)))
            elif found := FUNCTION.match(body):
                kind, name, args = found.groups()
                if inside and name in INNER.get(inside[0], ()):
                    pass
                elif name not in WORDS and kind.strip() not in WORDS and not name.startswith("_") and "detail" not in where:
                    rows.append(dict(name=name, kind="method" if inside else "function", space=where,
                                     type=inside[0] if inside else None, args=args, returns=kind.strip(),
                                     about=comment(lines, i, line)))
            elif inside and inside[0] in INNER and (found := MEMBER.match(body)):
                for name in re.findall(r"\*?(\w+)(?: = [^,;]+)?(?:, |$)", found[2]):
                    if name not in INNER[inside[0]]:
                        rows.append(dict(name=name, kind="member", space=where, type=inside[0], returns=found[1],
                                         about=comment(lines, i, line)))
        if short and "ARC_" in body and not body.startswith("#"):
            rows += [dict(name=n, kind="constant", space="", about=comment(lines, i, line)) for n in MACRO.findall(body)]
        depth += body.count("{") - body.count("}")
        while holder and depth <= holder[-1][1]:
            holder.pop()
        while space and depth <= space[-1][1]:
            space.pop()
    return rows


@lru_cache(maxsize=4)
def headers(folder):
    rows, seen = [], set()
    for name in HEADERS:
        file = folder / name
        if file.is_file():
            for row in scan(file.read_text(encoding="utf-8"), name.endswith("system_api.h")):
                if name.endswith("system_api.h") and row["kind"] != "constant":
                    continue
                key = row["name"], row.get("type"), row.get("args")
                if key not in seen:
                    seen.add(key)
                    rows.append(row)
    return rows


def collect(root, files=None):
    """Hints for the scripts of a game. `files` is its open scene draft."""
    rows = list(headers(sdk.sdk_root(sdk.metadata(root).get("sdk"))))
    if files is None and (root / "studio.json").is_file():
        files = scenes.documents(root)
    scripts, words = {}, []
    if files:
        studio = files["studio.json"]
        scripts = {source: spec["fields"] for source, spec in (studio.get("runtime") or {}).get("scripts", {}).items()}
        words += [dict(name=spec["type"], kind="script", space="game_scripts", about=source)
                  for source, spec in (studio.get("runtime") or {}).get("scripts", {}).items()]
        for path, doc in files.items():
            if path.endswith(".scene.json"):
                words.append(dict(name=doc["id"], kind="scene", space="", about=doc["name"]))
                words += [dict(name=o["id"], kind="object", space="", about=f"{o['name']}, {doc['name']}") for o in doc["objects"]]
        words += [dict(name=e["name"], kind="asset", space="", about=e["type"]) for e in files.get("assets.json", [])]
    return dict(sdk=rows, game=words, fields=scripts)
