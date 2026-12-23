"""Add an independent updater runtime to a clean Desktop + Core layout."""
import argparse
import base64
import os
import tempfile
import json
from pathlib import Path
import re
import shutil
import subprocess
import tomllib

from updater import Manager, PYTHON, compatible

ROOT = Path(__file__).resolve().parents[1]


def prepare(base, executable, published=None):
    if Path(executable).name != executable:
        raise ValueError("Expected the filename of the Desktop executable")
    config = dict(executable=executable)
    if base.parent.name == "Contents":  # of a Mac app
        config = dict(executable="../MacOS/" + executable,
                      downloaded=f"{base.parents[1].name}/Contents/MacOS/{executable}")
    if not (base / config["executable"]).is_file():
        raise ValueError("There is no Desktop here")
    pubspec = (ROOT / "desktop/pubspec.yaml").read_text()
    desktop = re.search(r"^version: (\d+\.\d+\.\d+)\+", pubspec, re.M)[1]
    core = tomllib.loads((ROOT / "pyproject.toml").read_text())["project"]["version"]
    spec = json.loads((ROOT / "desktop/compatibility.json").read_bytes())
    pair = {name: dict(version=version, spec=spec) for name, version in (("desktop", desktop), ("studio", core))}
    updater = base / "updater"
    config["pair"] = pair
    updater.mkdir()
    if published:
        public = base64.b64decode(os.environ["ARCLET_RELEASE_PUB"], validate=True)
        if len(public) != 32:
            raise ValueError("Invalid public key")
        (updater / "release.pub").write_bytes(public)
        (updater / "install.json").write_text(json.dumps(config), encoding="utf-8")
        with tempfile.TemporaryDirectory(dir=base) as work:
            manager = Manager(base, Path(work))
            item = manager.release("studio", published, "")
            if not compatible(spec, item["spec"]):
                raise ValueError("Incompatible published Core")
            core_dir = manager.install("studio", item)
            (Path(work) / core_dir["dir"] / "core").rename(base / "core")
            pair["studio"] = dict(version=published, spec=item["spec"])

    # Keep the bootstrap independent even if the entire active Core is missing.
    shutil.copytree(base / "core/python", updater / "python", symlinks=True,
                    ignore=shutil.ignore_patterns("arclet_*", "__pycache__", "pip", "pip-*", "idlelib", "tkinter"))
    shutil.copy2(ROOT / "tools/updater.py", updater)
    (updater / "install.json").write_text(json.dumps(config), encoding="utf-8")
    with tempfile.TemporaryDirectory() as work:
        Manager(base, Path(work)).probe(pair)
        subprocess.run([updater / PYTHON, "-IB", updater / "updater.py", "resolve"],
                       input=b"{}", check=True, timeout=30)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("base", type=Path)
    parser.add_argument("executable")
    parser.add_argument("--published-core")
    args = parser.parse_args()
    prepare(args.base.resolve(), args.executable, args.published_core)
