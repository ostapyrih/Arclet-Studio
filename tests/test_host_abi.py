"""Simulation must reject incompatible projects before invoking the compiler."""
import contextlib
import io
from pathlib import Path
import tempfile
from unittest import TestCase
from unittest.mock import patch

from arclet_studio import ENGINE_ABI, game_abi, main


class HostABI(TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.sdk = Path(folder.name)
        self.header = self.sdk / "engine/include/arclet/abi.h"
        self.header.parent.mkdir(parents=True)

    def test_native_header(self):
        self.header.write_text("#define ARC_ABI_MAJOR 1\n#define ARC_ABI_MINOR 0\n")
        self.assertEqual(game_abi(self.sdk), ENGINE_ABI)

    def test_incomplete_or_duplicate_header(self):
        for major in ("", "#define ARC_ABI_MAJOR 1\n" * 2):
            self.header.write_text(major + "#define ARC_ABI_MINOR 0\n")
            with self.assertRaisesRegex(ValueError, "ARC_ABI_MAJOR"):
                game_abi(self.sdk)

    def test_cli_errors_do_not_start_compiler(self):
        for version in (None, (0, 3), (1, 1)):
            if version:
                self.header.write_text(f"#define ARC_ABI_MAJOR {version[0]}\n#define ARC_ABI_MINOR {version[1]}\n")
            error = io.StringIO()
            with patch("arclet_sdk.Project.open") as project, patch("arclet_sdk.metadata") as metadata, patch("subprocess.run") as compiler, \
                    patch("sys.argv", ["arclet-studio", "sim", "."]), contextlib.redirect_stderr(error):
                project.return_value.sdk = self.sdk
                metadata.return_value = {"sdk": "0.2.11"}
                self.assertEqual(main(), 1)
                compiler.assert_not_called()
            self.assertIn("SDK", error.getvalue())
            self.assertNotIn("Traceback", error.getvalue())
