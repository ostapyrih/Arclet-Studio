"""Stage portable candidates and authenticate archives before extraction."""
import argparse
import hashlib
import json
from pathlib import Path
import re
import subprocess
import tomllib

from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey, Ed25519PublicKey

ROOT = Path(__file__).resolve().parents[1]
TARGETS = {
    "x86_64-pc-windows-msvc": ("windows", "x64"),
    "x86_64-unknown-linux-gnu": ("linux", "x64"),
    "aarch64-apple-darwin": ("macos", "arm64"),
    "x86_64-apple-darwin": ("macos", "x64"),
}


def asset(path, system, cpu):
    if not path.is_file() or path.is_symlink():
        raise ValueError("Expected a regular release file")
    with path.open("rb") as stream:
        digest = hashlib.file_digest(stream, "sha256").hexdigest()
    return dict(os=system, arch=cpu, size=path.stat().st_size, sha256=digest)


def stage(folder, component):
    """Write the manifest of the one archive in folder, from a checkout of the exact source it was built from."""
    commit = subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=ROOT, text=True).strip()
    if component == "studio":
        prefix, version = "core", tomllib.loads((ROOT / "pyproject.toml").read_text())["project"]["version"]
    else:
        pubspec = (ROOT / "desktop/pubspec.yaml").read_text()
        prefix, version = "desktop", re.search(r"^version: (\d+\.\d+\.\d+)\+", pubspec, re.M)[1]
    found = [(target, path) for target, (system, _) in TARGETS.items()
             if (path := folder / f"{prefix}-{target}.{'zip' if system == 'windows' else 'tar.gz'}").exists()]
    if len(found) != 1:
        raise ValueError("Expected the archive of one system")
    [(target, path)] = found
    system, cpu = TARGETS[target]
    assets = {path.name: asset(path, system, cpu)}
    if component == "desktop":
        # Installers are for people. The updater reads only the archive.
        name = {"windows": f"ArcletStudio-Setup-{version}.exe", "linux": f"arclet-studio_{version}_amd64.deb",
                "macos": f"ArcletStudio-{version}-{cpu}.dmg"}[system]
        assets[name] = asset(folder / name, system, cpu)
    info = dict(schema=1, component=component, release_version=version, source_commit=commit,
                compatibility=json.loads((ROOT / "desktop/compatibility.json").read_bytes()), assets=assets)
    manifest = folder / f"{prefix}-{target}.json"
    manifest.write_bytes((json.dumps(info, sort_keys=True, indent=2) + "\n").encode())
    return manifest


def check_files(folder, info):
    if not info["assets"]:
        raise ValueError("Empty manifest")
    for name, metadata in info["assets"].items():
        if not re.fullmatch(r"[a-zA-Z0-9][a-zA-Z0-9._+-]*", name):
            raise ValueError("Invalid asset name")
        if asset(folder / name, metadata["os"], metadata["arch"]) != metadata:
            raise ValueError(f"Corrupt asset {name}")


def sign(manifest, key):
    raw = manifest.read_bytes()
    check_files(manifest.parent, json.loads(raw))
    Path(f"{manifest}.sig").write_bytes(key.sign(raw))


def verify(manifest, trusted_key, component, version):
    raw = manifest.read_bytes()
    trusted_key.verify(Path(f"{manifest}.sig").read_bytes(), raw)
    info = json.loads(raw)
    if (info["schema"], info["component"], info["release_version"]) != (1, component, version):
        raise ValueError("Unexpected release")
    check_files(manifest.parent, info)
    return info


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="action", required=True)
    command = commands.add_parser("stage")
    command.add_argument("folder", type=Path)
    command.add_argument("component", choices=["studio", "desktop"])
    for action in ("sign", "verify"):
        command = commands.add_parser(action)
        command.add_argument("manifest", type=Path)
        if action == "verify":
            command.add_argument("component", choices=["studio", "desktop"])
        command.add_argument("key", type=Path, help="External raw Ed25519 key file")
        if action == "verify":
            command.add_argument("version")
    args = parser.parse_args()
    if args.action == "stage":
        print(stage(args.folder, args.component))
    elif args.action == "sign":
        sign(args.manifest, Ed25519PrivateKey.from_private_bytes(args.key.read_bytes()))
    else:
        verify(args.manifest, Ed25519PublicKey.from_public_bytes(args.key.read_bytes()),
               args.component, args.version)
