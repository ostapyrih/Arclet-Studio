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
    # Stage from a trusted checkout of the exact source used for this build.
    commit = subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=ROOT, text=True).strip()
    spec = json.loads((ROOT / "desktop/compatibility.json").read_bytes())
    if component == "studio":
        info = json.loads((folder / "release.json").read_bytes())
        version = tomllib.loads((ROOT / "pyproject.toml").read_text())["project"]["version"]
        if (info["component"], info["source_commit"], info["release_version"]) != (component, commit, version):
            raise ValueError("Core assets from another build")
        info["compatibility"].update(spec)
    else:
        pubspec = (ROOT / "desktop/pubspec.yaml").read_text()
        version = re.search(r"^version: (\d+\.\d+\.\d+)\+", pubspec, re.M)[1]
        info = dict(schema=1, component=component, release_version=version, source_commit=commit,
                    compatibility=spec, assets={})
    prefix = "core" if component == "studio" else "desktop"
    found = False
    for target, (system, cpu) in TARGETS.items():
        ext = "zip" if system == "windows" else "tar.gz"
        path = folder / f"{prefix}-{target}.{ext}"
        if path.exists():
            info["assets"][path.name] = asset(path, system, cpu)
            found = True
    if not found:
        raise ValueError("Missing portable archives")
    if component == "desktop":
        # Installers are for people. The updater reads only the archives above.
        for name, system in ((f"ArcletStudio-Setup-{version}.exe", "windows"),
                             (f"arclet-studio_{version}_amd64.deb", "linux")):
            if (folder / name).exists():
                info["assets"][name] = asset(folder / name, system, "x64")
    (folder / "release.json").write_bytes((json.dumps(info, sort_keys=True, indent=2) + "\n").encode())
    check_files(folder, info)
    files = sorted([*info["assets"], "release.json"])
    (folder / "SHA256SUMS").write_text("".join(
        f"{asset(folder / name, 'any', 'any')['sha256']}  {name}\n" for name in files))


def check_files(folder, info):
    if not info["assets"]:
        raise ValueError("Empty manifest")
    for name, metadata in info["assets"].items():
        if not re.fullmatch(r"[a-zA-Z0-9][a-zA-Z0-9._+-]*", name):
            raise ValueError("Invalid asset name")
        if asset(folder / name, metadata["os"], metadata["arch"]) != metadata:
            raise ValueError(f"Corrupt asset {name}")


def sign(folder, key):
    raw = (folder / "release.json").read_bytes()
    check_files(folder, json.loads(raw))
    (folder / "release.json.sig").write_bytes(key.sign(raw))


def verify(folder, trusted_key, component, version):
    raw = (folder / "release.json").read_bytes()
    trusted_key.verify((folder / "release.json.sig").read_bytes(), raw)
    info = json.loads(raw)
    if (info["schema"], info["component"], info["release_version"]) != (1, component, version):
        raise ValueError("Unexpected release")
    check_files(folder, info)
    return info


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="action", required=True)
    for action in ("stage", "sign", "verify"):
        command = commands.add_parser(action)
        command.add_argument("folder", type=Path)
        if action != "sign":
            command.add_argument("component", choices=["studio", "desktop"])
        if action != "stage":
            command.add_argument("key", type=Path, help="External raw Ed25519 key file")
        if action == "verify":
            command.add_argument("version")
    args = parser.parse_args()
    if args.action == "stage":
        stage(args.folder, args.component)
    elif args.action == "sign":
        sign(args.folder, Ed25519PrivateKey.from_private_bytes(args.key.read_bytes()))
    else:
        verify(args.folder, Ed25519PublicKey.from_public_bytes(args.key.read_bytes()),
               args.component, args.version)
