import base64
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch

from cryptography.hazmat.primitives import serialization
from tools import setup_signing as setup


class OwnerSetup(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.folder = Path(temp.name)
        mock = patch.object(setup.getpass, "getpass", return_value="test backup password")
        mock.start()
        self.addCleanup(mock.stop)

    @patch.object(subprocess, "run")
    def test_backup_resume_and_stdin(self, run):
        run.return_value.stdout = b""
        setup.setup(self.folder)
        backup = self.folder / "studio-release.pem"
        encrypted = backup.read_bytes()
        self.assertIn(b"ENCRYPTED PRIVATE KEY", encrypted)
        key = serialization.load_pem_private_key(encrypted, b"test backup password")
        secret = base64.b64encode(key.private_bytes_raw())
        public = base64.b64encode(key.public_key().public_bytes_raw())
        self.assertIn(public.decode(), run.call_args_list[-2].args[0])
        self.assertEqual(run.call_args.args[0][:4], ["gh", "secret", "set", setup.SECRET])
        self.assertEqual(run.call_args.kwargs["input"], secret)
        self.assertNotIn(secret.decode(), str(run.call_args.args))
        run.reset_mock()
        run.side_effect = [subprocess.CompletedProcess([], 0, stdout=data) for data in (b"", public, b"")]
        setup.setup(self.folder)
        self.assertEqual(run.call_count, 3)
        self.assertEqual(run.call_args.kwargs["input"], secret)
        self.assertEqual(backup.read_bytes(), encrypted)

    @patch.object(setup, "gh")
    def test_existing_or_inaccessible_secrets(self, gh):
        for result in ([b"ARCLET_RELEASE_KEY\n", b"existing"], [b"", b"existing"],
                       [subprocess.CalledProcessError(1, ["gh"])]):
            gh.reset_mock()
            gh.side_effect = result
            with self.assertRaises((ValueError, subprocess.CalledProcessError)):
                setup.setup(self.folder)
            self.assertTrue(all(call.args[0] == "api" for call in gh.call_args_list))
            self.assertFalse(list(self.folder.iterdir()))
