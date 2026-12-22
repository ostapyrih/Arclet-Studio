import json
from pathlib import Path
import subprocess
import tempfile
import tomllib
import unittest

from cryptography.exceptions import InvalidSignature
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey

from tools import distribution as dist


class DistributionTests(unittest.TestCase):
    def test_authenticate_before_unpacking(self):
        with tempfile.TemporaryDirectory() as tmp:
            folder = Path(tmp)
            archive = folder / "desktop-x86_64-pc-windows-msvc.zip"
            archive.write_bytes(b"fixture")
            dist.stage(folder, "desktop")
            key = Ed25519PrivateKey.generate()
            dist.sign(folder, key)
            manifest = folder / "release.json"
            version = json.loads(manifest.read_bytes())["release_version"]

            def verify():
                return dist.verify(folder, key.public_key(), "desktop", version)

            self.assertEqual(verify()["assets"][archive.name]["arch"], "x64")
            with self.assertRaises(ValueError):
                dist.verify(folder, key.public_key(), "studio", version)
            with self.assertRaises(InvalidSignature):
                dist.verify(folder, Ed25519PrivateKey.generate().public_key(), "desktop", version)
            archive.write_bytes(b"changed")
            with self.assertRaises(ValueError):
                verify()
            archive.write_bytes(b"fixture")
            manifest.write_bytes(manifest.read_bytes() + b" ")
            with self.assertRaises(InvalidSignature):
                verify()

    def test_macos_joins_a_published_core(self):
        version = tomllib.loads((dist.ROOT / "pyproject.toml").read_text())["project"]["version"]
        commit = subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=dist.ROOT, text=True).strip()
        key = Ed25519PrivateKey.generate()
        with tempfile.TemporaryDirectory() as tmp:
            folder = Path(tmp)
            (folder / "release.json").write_text(json.dumps(dict(
                schema=1, component="studio", release_version=version, source_commit=commit,
                compatibility={}, assets={})))
            for names in (["core-x86_64-pc-windows-msvc.zip", "core-x86_64-unknown-linux-gnu.tar.gz"],
                          ["core-aarch64-apple-darwin.tar.gz", "core-x86_64-apple-darwin.tar.gz"]):
                before = json.loads((folder / "release.json").read_bytes())["assets"]
                for name in names:
                    (folder / name).write_bytes(name.encode())
                dist.stage(folder, "studio")
                dist.sign(folder, key)
                after = dist.verify(folder, key.public_key(), "studio", version)["assets"]
                self.assertEqual(after, before | {name: after[name] for name in names})
            self.assertEqual(len(after), 4)

    def test_reject_unsafe_names(self):
        for name in ("../escape", "/absolute", "C:\\bad", "file:stream"):
            with self.assertRaises(ValueError):
                dist.check_files(Path("."), {"assets": {name: {}}})
