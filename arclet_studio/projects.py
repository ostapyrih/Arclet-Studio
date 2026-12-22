"""Project operations shared by Studio clients. None of them contacts the network but sync."""
from importlib.metadata import entry_points
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

import arclet_sdk as sdk
from . import ENGINE_ABI, game_abi
from . import scenes, tools as packages

FIRST_COMPATIBLE = (0, 2, 0)  # the first published SDK with ENGINE_ABI


def provider():
    return next(iter(entry_points(group="arclet.studio", name="network")), None)


def devices():
    try:
        from serial.tools.list_ports import comports
    except ImportError:
        return {"usb": False, "ports": []}
    return {"usb": True, "ports": sorted(p.device for p in comports())}


def number(pin):
    return tuple(map(int, sdk.version(pin).split(".")))


def catalog(projects=()):
    """Installed and published SDKs, newest first, with the host simulator's verdict.

    Each row names the ones of these game folders that are pinned to it."""
    if not isinstance(projects, (list, tuple)) or not all(isinstance(p, str) for p in projects):
        raise ValueError("Expected project folders")
    pinned = {}
    for path in projects:
        try:
            pinned.setdefault(sdk.metadata(path).get("sdk"), []).append(path)
        except (OSError, ValueError):
            pass  # a moved or broken project does not hide the versions
    folder = sdk.home() / "sdks"
    installed = {p.parent.name: p.parent for p in folder.glob("*/sdk.json") if p.parent.name[:1].isdigit()}
    rows = []
    for pin in sorted(installed.keys() | sdk.RELEASES.keys(), key=number, reverse=True):
        if pin in installed:
            try:
                fits = game_abi(installed[pin]) == ENGINE_ABI
            except ValueError:
                fits = False
        else:
            fits = number(pin) >= FIRST_COMPATIBLE
        size = sum(f.stat().st_size for f in installed[pin].rglob("*") if f.is_file()) if pin in installed else 0
        rows.append(dict(version=pin, installed=pin in installed, published=pin in sdk.RELEASES, compatible=fits,
                         scenes=scenes.supported(pin), bytes=size, projects=pinned.get(pin, [])))
    return rows


TEMPLATES = ("2d", "platformer", "code")
DISPLAYS = ("color", "mono")


def create(path, title=None, version=None, template="code", display=None):
    """A new game in a new folder named by its ID: scenes from Studio, or the SDK's own code template."""
    if not isinstance(path, str) or title is not None and not isinstance(title, str):
        raise ValueError("Expected a folder and an optional title")
    if template not in TEMPLATES:
        raise ValueError("Expected a template: " + ", ".join(TEMPLATES))
    display = list(DISPLAYS) if display is None else display
    if not isinstance(display, list) or not display or any(d not in DISPLAYS for d in display):
        raise ValueError("Choose a color or mono display, or both")
    root = Path(path)
    if not root.is_absolute() or not root.parent.is_dir():
        raise ValueError("Choose an existing parent folder")
    rows = [r for r in catalog() if r["installed"] and r["compatible"]]
    if version is None and rows:
        version = rows[0]["version"]
    if version not in [r["version"] for r in rows]:
        raise ValueError("Install a compatible SDK first")
    if root.exists():
        raise ValueError("This folder already exists")
    if template != "code" and not scenes.supported(version):
        raise ValueError(f"SDK {version} has no scenes. Choose another SDK or the code template")
    sdk.game_id(root.name)
    title = title and title.strip() or None
    # The folder appears complete: a failure leaves nothing behind.
    with tempfile.TemporaryDirectory(dir=root.parent, prefix=".arclet-new-") as work:
        made = Path(work) / root.name
        sdk.Project.create(made, title, pin=version)
        manifest = json.loads((made / "game.json").read_text(encoding="utf-8"))
        if template != "code":
            shutil.rmtree(made)
            shutil.copytree(Path(__file__).with_name("templates") / template, made)
        manifest["display"] = [d for d in DISPLAYS if d in display]
        (made / "game.json").write_text(json.dumps(manifest, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
        made.rename(root)
    return root


def bundle(root):
    """The same package as arclet bundle: Core never packs sources itself."""
    from arclet_sdk import bundle as sources
    made = sources.export(root)
    return dict(made.summary(), package=str(made.write(root / "build")))


def tools():
    """What the host simulator and Local Runtime find on PATH."""
    windows = os.name == "nt"
    compiler = os.environ.get("CXX") or ("g++" if windows else "c++")
    return dict(compiler=bool(shutil.which(compiler)), compilerName=compiler,
                runtime={name: bool(shutil.which(name)) for name in ("clang++", "wasm-ld", "node")},
                packages=packages.state())


def describe(root):
    data = sdk.metadata(root)
    return {"path": str(root), "id": sdk.game_id(data.get("id")), "sdk": data.get("sdk")}


def validate(root, manifest=None):
    data = sdk.metadata(root) if manifest is None else manifest
    pin = data.get("sdk")
    path = sdk.sdk_root(pin)
    if game_abi(path) != ENGINE_ABI:
        raise ValueError("Incompatible game ABI. Select SDK 0.2.0")
    # Use the pinned packer's manifest rules without importing project code or
    # sharing a Python module cache across different SDK versions.
    script = """import sys
sys.path.insert(0,sys.argv[1])
import arcpack
try:
    arcpack.manifest_with_policy(sys.argv[2], sys.argv[3], 0, game=True)
except (ValueError, KeyError, TypeError, AttributeError) as e:
    sys.exit(str(e))
"""
    with tempfile.TemporaryDirectory() as work:
        source = Path(work) / "game.json"
        source.write_text(json.dumps(data), encoding="utf-8")
        check = subprocess.run([sys.executable, "-X", "utf8", "-IB", "-c", script, path / "sdk/tools",
                                sdk.game_id(data.get("id")), source], capture_output=True, timeout=10)
        if check.returncode:
            raise ValueError("Invalid game.json: " + check.stderr.decode(errors="replace").strip().split("\n")[-1][:300])
    result = {"sdk": pin, "abi": list(ENGINE_ABI)}
    if (root / "studio.json").exists():
        from .scenes import Index
        index = Index(root, pin)
        result["scenes"] = dict(start=index.start, items=index.items)
        if index.runtime is not None:
            if not (path / "sdk/tools/scene_build.py").is_file():
                raise ValueError("Selected SDK lacks the scene compiler")
            result["scenes"]["scripts"] = index.runtime
    return result


def select(root, version):
    path = root / "game.json"
    if path.is_symlink():
        raise ValueError("Cannot edit a symlinked manifest")
    raw = path.read_bytes()
    data = sdk.metadata(root)
    data["sdk"] = version
    result = validate(root, data)
    with tempfile.TemporaryDirectory(dir=root) as work:
        staged = Path(work) / "game.json"
        staged.write_text(json.dumps(data, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
        staged.chmod(path.stat().st_mode & 0o777)
        if path.read_bytes() != raw:
            raise ValueError("Manifest changed during selection")
        staged.replace(path)
    return result
