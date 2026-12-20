import json
from pathlib import Path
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

    def test_reject_unsafe_names(self):
        for name in ("../escape", "/absolute", "C:\\bad", "file:stream"):
            with self.assertRaises(ValueError):
                dist.check_files(Path("."), {"assets": {name: {}}})
