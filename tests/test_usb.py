import hashlib
import json
import os
from pathlib import Path
import sys
import tempfile
from types import SimpleNamespace
import unittest
from unittest.mock import patch

from arclet_studio import files, platform_io, scenes, usb


def port(device, vid=0x10C4, pid=0xEA60, serial="ABC1", location="1-2"):
    return SimpleNamespace(device=device, vid=vid, pid=pid, serial_number=serial, location=location)


class UsbTest(unittest.TestCase):
    def setUp(self):
        home = tempfile.TemporaryDirectory()
        self.addCleanup(home.cleanup)
        env = patch.dict(os.environ, ARCLET_HOME=home.name)
        env.start()
        self.addCleanup(env.stop)

    def test_only_boards_and_their_names(self):
        rows = [port("COM1", vid=None, pid=None, serial=None), port("COM9", vid=0x8087), port("COM5"),
                port("COM6", serial="0001", location="1-3"), port("COM7", serial="0001", location="1-4")]
        with patch.object(usb, "ports", lambda: [p for p in rows if p.vid in usb.CHIPS]):
            self.assertEqual([(r["port"], r["name"]) for r in usb.listed()], [("COM5", None), ("COM6", None), ("COM7", None)])
            usb.remember("COM5", "breadboard-mono")
            usb.remember("COM6", "")
            usb.remember("COM1", "h1-s3-r1")
            usb.remember("COM5", "")  # developer mode was turned off: the name is still known
            self.assertEqual([r["name"] for r in usb.listed()], ["Breadboard Mono", "Arclet", None])
            rows[2].device = "COM12"  # another cable socket, the same console
            self.assertEqual({r["port"]: r["name"] for r in usb.listed()}["COM12"], "Breadboard Mono")

    def test_ports_of_the_computer_are_left_out(self):
        comports = lambda: [port("COM1", vid=None), port("COM3")]
        with patch.dict(sys.modules, {"serial": SimpleNamespace(), "serial.tools": SimpleNamespace(),
                                      "serial.tools.list_ports": SimpleNamespace(comports=comports)}):
            self.assertEqual([p.device for p in usb.ports()], ["COM3"])


class GitProgramTest(unittest.TestCase):
    def test_installed_after_studio_started(self):
        with tempfile.TemporaryDirectory() as folder:
            name = "git.exe" if os.name == "nt" else "git"
            program = Path(folder) / name
            program.write_bytes(b"")
            program.chmod(0o755)
            with patch.dict(os.environ, PATH=""), patch.object(platform_io, "WINDOWS", True), \
                    patch.object(platform_io, "registry", lambda root, key, value: folder if value == "Path" else ""):
                self.assertEqual(Path(platform_io.git()), program)

    @unittest.skipUnless(os.name == "nt", "the Windows registry")
    def test_registry(self):
        with patch.dict(os.environ, PATH=""):
            self.assertTrue(platform_io.git())


class ProjectFilesTest(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = Path(folder.name).resolve()

    def write(self, name, data):
        (self.root / name).write_text(json.dumps(data), encoding="utf-8")

    def test_files_written_by_hand(self):
        self.assertEqual((scenes.use(self.root), scenes.inspect(self.root)), (("code", None), None))
        self.write("game.json", dict(id="game", sdk="0.2.10"))
        wrong = dict(schema=1, start="main", assets={}, scenes=["main"])
        self.write("studio.json", wrong)
        with self.assertRaisesRegex(ValueError, 'studio.json: .*"scenes"'):
            scenes.inspect(self.root)
        self.write("assets.json", dict(assets=[]))
        with self.assertRaisesRegex(ValueError, "assets.json: expected a list"):
            scenes.inspect(self.root)
        self.write("assets.json", ["hero"])
        with self.assertRaisesRegex(ValueError, "assets.json/0"):
            scenes.inspect(self.root)

    def test_scenes_or_code(self):
        self.write("game.json", dict(id="game", sdk="0.2.10"))
        (self.root / "main.cpp").write_text("int game_main(const ArcSys *) {}")
        self.assertEqual(scenes.use(self.root), ("code", None))
        self.write("studio.json", dict(schema=1, start="main", assets={}, runtime={}))
        with self.assertRaisesRegex(ValueError, "^studio.json: .*not both, and main.cpp has game_main"):
            scenes.inspect(self.root)
        self.assertIn("not both", files.tree(self.root)["problem"])

    def test_guides(self):
        (self.root / "CLAUDE.md").write_text("mine")
        self.assertEqual(files.guide(self.root), dict(created=["AGENTS.md", ".claude/settings.json"]))
        self.assertEqual((self.root / "CLAUDE.md").read_text(), "mine")
        self.assertIn("game_settings", (self.root / "AGENTS.md").read_text())
        self.assertEqual(files.guide(self.root), dict(created=[]))
        # An old guide of Studio is renewed, one that the author changed is not.
        (self.root / "AGENTS.md").write_text("old")
        self.assertEqual(files.guide(self.root), dict(created=[]))
        with patch.object(files, "GUIDES", {hashlib.sha256(b"old").hexdigest()}):
            self.assertEqual(files.guide(self.root), dict(created=["AGENTS.md"]))


if __name__ == "__main__":
    unittest.main()
