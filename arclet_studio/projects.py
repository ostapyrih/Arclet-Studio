"""Project operations shared by Studio clients. Only sync contacts the network."""
from importlib.metadata import entry_points
import json
from pathlib import Path
import subprocess
import sys
import tempfile

import arclet_sdk as sdk
from . import ENGINE_ABI, game_abi


def provider():
    return next(iter(entry_points(group="arclet.studio", name="network")), None)


def devices():
    try:
        from serial.tools.list_ports import comports
    except ImportError:
        return {"usb": False, "ports": []}
    return {"usb": True, "ports": sorted(p.device for p in comports())}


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
        check = subprocess.run([sys.executable, "-IB", "-c", script, path / "sdk/tools",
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
