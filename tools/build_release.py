"""Build deterministic release files from the repository's committed HEAD."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tarfile
import tempfile
import tomllib
import zipfile

ROOT = Path(__file__).resolve().parents[1]
COMPONENT = "studio"
SEMVER = r"(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)"


def git(*args):
    return subprocess.check_output(["git", *args], cwd=ROOT, text=True).strip()


def project_info(root):
    return tomllib.loads((root / "pyproject.toml").read_text())["project"]


def build_release(destination):
    commit = git("rev-parse", "HEAD")
    epoch = git("show", "-s", "--format=%ct", commit)
    destination = destination.resolve()
    if destination.exists() and (not destination.is_dir() or any(destination.iterdir())):
        raise ValueError("Use an empty release output directory")
    with tempfile.TemporaryDirectory(prefix="arclet-release-") as tmp:
        base = Path(tmp)
        source = base / "source"
        source.mkdir()
        snapshot = base / "source.tar"
        git("archive", "--format=tar", f"--output={snapshot}", commit)
        with tarfile.open(snapshot) as content:
            content.extractall(source, filter="data")
        project = project_info(source)
        version = project["version"]
        if not re.fullmatch(SEMVER, version):
            raise ValueError("Release version must be X.Y.Z")
        stage = base / "out"
        stage.mkdir()
        env = dict(os.environ, SOURCE_DATE_EPOCH=epoch, PYTHONHASHSEED="0")
        subprocess.run([sys.executable, "-m", "pip", "wheel", "--no-build-isolation", "--no-deps",
                        "--no-index", "--no-cache-dir", "--wheel-dir", stage, source],
                       cwd=source, env=env, check=True)
        wheel = stage / f"{project['name'].replace('-', '_')}-{version}-py3-none-any.whl"
        if not wheel.is_file():
            raise ValueError(f"Missing expected universal wheel: {wheel.name}")
        compatibility = {"python": project["requires-python"], "dependencies": project["dependencies"]}
        subprocess.run([sys.executable, "tools/export_os.py", ".", "--out", stage],
                       cwd=source, env=env, check=True)
        # Preserve the host source export's baseline; the Python manager can
        # inspect and build newer, separately pinned game SDKs.
        compatibility.update(json.loads((source / "desktop/compatibility.json").read_bytes()))
        compatibility.update(game_sdk="0.2.0", verified_game_sdk="0.2.6",
                             service_checks={"sdk": "0.2.6", "cli": "0.2.12", "os": "0.2.24",
                                             "network_commit": "00bf3761e7e47140dab051f8ae693593e66f3d67362c6064a91c2e46c89c94ea"},
                             arclet_abi="1.0", os_source_layout=1)
        checks = ["services.py", "storage_game.cpp"] + [
            f"{name}_smoke.py" for name in ("rpc", "database", "storage", "achievements",
                                            "matchmaking", "runtime", "profile")]
        with zipfile.ZipFile(stage / f"studio-service-checks-{version}.zip", "w") as archive:
            for name in checks:
                archive.writestr(zipfile.ZipInfo(name), (source / "tests" / name).read_bytes())
            for name in ("PROTOCOL.md", "LICENSE"):
                archive.writestr(zipfile.ZipInfo(name), (source / name).read_bytes())
        files = sorted(stage.iterdir())
        entries = {p.name: {"os": "any", "arch": "any", "sha256": hashlib.sha256(p.read_bytes()).hexdigest(), "size": p.stat().st_size}
                   for p in files}
        (stage / "release.json").write_text(json.dumps({
            "schema": 1, "component": COMPONENT, "release_version": version,
            "source_commit": commit, "compatibility": compatibility, "assets": entries,
        }, sort_keys=True, indent=2) + "\n")
        files = sorted(stage.iterdir())
        (stage / "SHA256SUMS").write_text("".join(f"{hashlib.sha256(f.read_bytes()).hexdigest()}  {f.name}\n" for f in files))
        destination.mkdir(parents=True, exist_ok=True)
        import shutil
        for f in stage.iterdir():
            shutil.copyfile(f, destination / f.name)
    print(destination)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check-version", help="Ensure this version matches the package")
    parser.add_argument("--out", type=Path, default=ROOT / "dist")
    args = parser.parse_args()
    if args.check_version is not None:
        if (not re.fullmatch(SEMVER, args.check_version)
                or args.check_version != project_info(ROOT)["version"]):
            parser.error("Tag or requested version must match pyproject.toml exactly")
        return
    build_release(args.out)


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, subprocess.CalledProcessError) as e:
        sys.exit(str(e))
