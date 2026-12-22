import hashlib
import io
import os
from pathlib import Path
import tarfile
import tempfile
import unittest
from unittest.mock import patch

from arclet_studio import devices, tools
from arclet_studio.core import Core


class Home(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.home = Path(temp.name).resolve()
        env = patch.dict(os.environ, ARCLET_HOME=str(self.home))
        env.start()
        self.addCleanup(env.stop)
        for name in ("ARCLET_QEMU", "ARCLET_TOOLCHAIN"):
            os.environ.pop(name, None)


class DevicesTest(Home):
    def test_life_of_a_console(self):
        self.assertEqual(devices.listed(), [])
        one = devices.create("breadboard-mono")
        two = devices.create("kodeck-v05", " Друга ")
        self.assertEqual((one["name"], two["name"]), ("Breadboard Mono", "Друга"))
        self.assertTrue(two["audio"] and two["display"] == "color" and two["system"] is None)
        devices.rename(one["id"], "Моя")
        devices.booted(one["id"], "0.2.21")
        row = next(r for r in devices.listed() if r["id"] == one["id"])
        self.assertEqual((row["name"], row["system"], row["running"]), ("Моя", "0.2.21", False))
        flash = devices.folder(one["id"]) / devices.FLASH
        flash.write_bytes(b"games")
        with devices.hold(one["id"]):
            self.assertTrue(devices.running(one["id"]))
            for change in (devices.reset, devices.remove):
                with self.assertRaisesRegex(ValueError, "is running"):
                    change(one["id"])
            self.assertTrue(flash.exists())
        devices.reset(one["id"])
        self.assertFalse(flash.exists())
        self.assertIsNone(devices.read(one["id"]).get("system"))
        devices.remove(one["id"])
        self.assertEqual([r["id"] for r in devices.listed()], [two["id"]])

    def test_refuses_foreign_folders_and_names(self):
        for ident in ("../../x", "", None, "00000000", "ABCDEF12"):
            with self.assertRaises(ValueError):
                devices.remove(ident)
        for name in ("a" * 41, "a\nb", "  "):
            with self.assertRaises(ValueError):
                devices.create("h1", name)
        with self.assertRaises(ValueError):
            devices.create("unknown")
        self.assertEqual(devices.listed(), [])

    def test_core_announces_changes_and_needs_the_emulator(self):
        events = []
        core = Core(events.append)
        self.addCleanup(core.close)
        row = core.methods()["devices.create"](hardware="h1")
        self.assertEqual(events[-1]["event"], "devices")
        self.assertEqual(core.methods()["devices.list"]()["consoles"], [row])
        with patch.object(tools, "ready", return_value=False), self.assertRaisesRegex(ValueError, "emulator"):
            core.methods()["session.start"](target="qemu", device=row["id"], home=True)
        with self.assertRaises(ValueError):
            core.methods()["session.start"](target="host", home=True)


class ToolsTest(Home):
    def pack(self, name="qemu/bin/qemu-system-xtensa", code="#!/bin/sh\necho ready\n"):
        path = self.home / "tool.tar.xz"
        with tarfile.open(path, "w:xz") as pack:
            item = tarfile.TarInfo(name)
            item.size, item.mode = len(code), 0o755
            pack.addfile(item, io.BytesIO(code.encode()))
        return path

    def install(self, path, digest=None):
        source = tools.Archive(path.as_uri(), digest or hashlib.sha256(path.read_bytes()).hexdigest(), 1)
        steps = []
        with patch.object(tools, "archive", return_value=source):
            tools.install("emulator", lambda done, total: steps.append((done, total)))
        return steps

    @unittest.skipIf(os.name == "nt", "the stand-in program is a shell script")
    def test_installs_and_points_the_build_at_it(self):
        path = self.pack()
        steps = self.install(path)
        self.assertEqual(steps[-1], (path.stat().st_size,) * 2)
        env = {"PATH": ""}
        tools.environment(env)
        self.assertEqual(env, {"PATH": "", "ARCLET_QEMU": str(tools.installed("emulator") / "qemu-system-xtensa")})
        env = {"PATH": "", "ARCLET_QEMU": "/own"}
        tools.environment(env)
        self.assertEqual(env["ARCLET_QEMU"], "/own")

    @unittest.skipIf(os.name == "nt", "the stand-in program is a shell script")
    def test_a_program_that_does_not_start_is_not_installed(self):
        with self.assertRaisesRegex(ValueError, "libslirp"):
            self.install(self.pack(code="#!/bin/sh\necho no libslirp >&2\nexit 127\n"))
        self.assertIsNone(tools.installed("emulator"))

    def test_refuses_a_changed_archive_and_outside_paths(self):
        with self.assertRaisesRegex(ValueError, "checksum"):
            self.install(self.pack(), "0" * 64)
        with self.assertRaises((ValueError, tarfile.TarError)):
            self.install(self.pack("../../evil"))
        self.assertIsNone(tools.installed("emulator"))
        self.assertEqual(list((self.home / "studio/tools").iterdir()), [])

    def test_every_system_has_pinned_archives(self):
        for tool in tools.TOOLS.values():
            self.assertEqual(len(tool.archives), 4)
            for source in tool.archives.values():
                self.assertRegex(source.sha256, "^[0-9a-f]{64}$")
                self.assertTrue(source.url.startswith("https://") and tool.version.replace("-", "_").split("_")[0] in source.url)
