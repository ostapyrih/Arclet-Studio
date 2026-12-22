import json
from pathlib import Path
import re
import tempfile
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
            with self.assertRaisesRegex(ValueError, "regular"):  # without its installer
                dist.stage(folder, "desktop")
            version = re.search(r"^version: (.*)\+", (dist.ROOT / "desktop/pubspec.yaml").read_text(), re.M)[1]
            (folder / f"ArcletStudio-Setup-{version}.exe").write_bytes(b"setup")
            manifest = dist.stage(folder, "desktop")
            key = Ed25519PrivateKey.generate()
            dist.sign(manifest, key)
            self.assertEqual(json.loads(manifest.read_bytes())["release_version"], version)

            def verify():
                return dist.verify(manifest, key.public_key(), "desktop", version)

            self.assertEqual(verify()["assets"][archive.name]["arch"], "x64")
            with self.assertRaises(ValueError):
                dist.verify(manifest, key.public_key(), "studio", version)
            with self.assertRaises(InvalidSignature):
                dist.verify(manifest, Ed25519PrivateKey.generate().public_key(), "desktop", version)
            archive.write_bytes(b"changed")
            with self.assertRaises(ValueError):
                verify()
            archive.write_bytes(b"fixture")
            manifest.write_bytes(manifest.read_bytes() + b" ")
            with self.assertRaises(InvalidSignature):
                verify()

    def test_every_system_has_its_own_manifest(self):
        for name in ("core-x86_64-pc-windows-msvc.zip", "core-aarch64-apple-darwin.tar.gz"):
            with tempfile.TemporaryDirectory() as tmp:
                folder = Path(tmp)
                (folder / name).write_bytes(b"core")
                manifest = dist.stage(folder, "studio")
                self.assertEqual(manifest.name, name.replace(".zip", "").replace(".tar.gz", "") + ".json")
                self.assertEqual(list(json.loads(manifest.read_bytes())["assets"]), [name])
                (folder / "core-x86_64-unknown-linux-gnu.tar.gz").write_bytes(b"other")
                with self.assertRaisesRegex(ValueError, "one system"):
                    dist.stage(folder, "studio")

    def test_reject_unsafe_names(self):
        for name in ("../escape", "/absolute", "C:\\bad", "file:stream"):
            with self.assertRaises(ValueError):
                dist.check_files(Path("."), {"assets": {name: {}}})
