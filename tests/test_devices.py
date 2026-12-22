import hashlib
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import io
import os
from pathlib import Path
import tarfile
import tempfile
import threading
import unittest
from unittest.mock import patch
from urllib.error import URLError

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
        self.assertEqual(one["account"], "test")
        devices.account(one["id"], "own")
        self.assertEqual(devices.read(one["id"])["account"], "own")
        with self.assertRaises(ValueError):
            devices.account(one["id"], "me")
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

    def test_two_consoles_start_with_one_game(self):
        core = Core(lambda event: None)
        self.addCleanup(core.close)
        a, b = (devices.create(kind)["id"] for kind in ("breadboard-mono", "kodeck-v05"))
        core.root = self.home / "game"
        (core.root / "build").mkdir(parents=True)
        (core.root / "build/game.arc").write_bytes(b"abc")
        with patch.object(tools, "ready", return_value=True), patch("arclet_studio.core.Job") as job, \
                patch("arclet_studio.core.sdk.Project.open") as project, \
                patch("arclet_studio.core.sdk.metadata", return_value={"version": "0.1.0"}):
            project.return_value.id = "game"
            for pair in (a, "00000000", 5):
                with self.assertRaises(ValueError):
                    core.launch("qemu", device=a, pair=pair)
            with self.assertRaisesRegex(ValueError, "second console"):
                core.launch("host", pair=b)
            core.launch("qemu", device=a, pair=b)
        self.assertEqual(job.call_args.args[1]["clients"], [
            dict(player=1, target="qemu", device=a, port=None), dict(player=2, target="qemu", device=b, port=None)])


class ToolsTest(Home):
    def pack(self, code="#!/bin/sh\necho ready\n", name="qemu/bin/qemu-system-xtensa"):
        path = self.home / "tool.tar.xz"
        with tarfile.open(path, "w:xz") as pack:
            for part, text in ((name, code), ("qemu/share/big", "x" * 100)):
                item = tarfile.TarInfo(part)
                item.size, item.mode = len(text), 0o755
                pack.addfile(item, io.BytesIO(text.encode()))
        return path

    def install(self, path, digest=None):
        source = tools.Archive(path.as_uri(), digest or hashlib.sha256(path.read_bytes()).hexdigest(), path.stat().st_size)
        steps = []
        with patch.object(tools, "archives", return_value=[source]):
            tools.install("emulator", lambda done, total: steps.append((done, total)))
        return steps

    def row(self):
        return next(row for row in tools.state() if row["name"] == "emulator")

    @unittest.skipIf(os.name == "nt", "the stand-in program is a shell script")
    def test_installs_updates_and_removes(self):
        old = tools.base() / "emulator-1.0"
        old.mkdir(parents=True)
        (old / "big").write_bytes(b"x" * 1000)
        self.assertEqual((self.row()["outdated"], self.row()["installed"], self.row()["bytes"]), (True, False, 1000))
        path = self.pack()
        self.assertEqual(self.install(path)[-1], (path.stat().st_size,) * 2)
        self.assertFalse(old.exists())
        self.assertTrue(self.row()["installed"] and self.row()["ready"] and not self.row()["outdated"])
        env = {"PATH": ""}
        tools.environment(env)
        self.assertEqual(env["ARCLET_QEMU"], str(tools.folder("emulator") / "qemu/bin/qemu-system-xtensa"))
        own = {"PATH": "", "ARCLET_QEMU": "/bin/sh"}
        tools.environment(own)
        self.assertEqual(own["ARCLET_QEMU"], "/bin/sh")
        tools.remove("emulator")
        self.assertEqual(self.row()["bytes"], 0)
        tools.environment(env)
        self.assertNotIn("ARCLET_QEMU", env)
        self.assertEqual([p.name for p in tools.base().iterdir()], ["lock"])

    @unittest.skipIf(os.name == "nt", "the stand-in program is a shell script")
    def test_a_program_that_does_not_start_is_not_installed(self):
        with self.assertRaisesRegex(ValueError, "libslirp"):
            self.install(self.pack("#!/bin/sh\necho no libslirp >&2\nexit 127\n"))
        self.assertIsNone(tools.installed("emulator"))

    def test_refuses_changed_archives_outside_paths_and_a_full_disk(self):
        with self.assertRaisesRegex(ValueError, "checksum"):
            self.install(self.pack(), "0" * 64)
        with self.assertRaises((ValueError, tarfile.TarError)):
            self.install(self.pack(name="../../evil"))
        with patch.object(tools.shutil, "disk_usage") as usage, self.assertRaisesRegex(ValueError, "free space"):
            usage.return_value.free = 1 << 20
            self.install(self.pack())
        self.assertIsNone(tools.installed("emulator"))
        self.assertEqual([p.name for p in tools.base().iterdir()], ["lock"])

    def test_download_goes_on_after_a_break_and_names_the_cause(self):
        data, asked = bytes(range(256)) * 40, []

        class Site(BaseHTTPRequestHandler):
            def do_GET(self):
                start = int(self.headers["Range"][6:-1])
                asked.append(start)
                self.send_response(206)
                self.send_header("Content-Length", str(len(data) - start))
                self.end_headers()
                self.wfile.write(data[start:start + 4000])  # and hangs up

            def log_message(self, *_):
                pass

        server = ThreadingHTTPServer(("127.0.0.1", 0), Site)
        self.addCleanup(server.server_close)
        threading.Thread(target=server.serve_forever, daemon=True).start()
        self.addCleanup(server.shutdown)
        source = tools.Archive(f"http://127.0.0.1:{server.server_port}/tool", "", len(data))
        with patch.object(tools.time, "sleep"):
            self.assertEqual(b"".join(tools._download(source, self.home / "tool")), data)
            self.assertEqual((self.home / "tool").read_bytes(), data)
            self.assertEqual(asked, [0, 4000, 8000])
            with self.assertRaisesRegex(ValueError, "from 127.0.0.1: .*(refused|10061)"):
                with patch.object(tools, "urlopen", side_effect=URLError(ConnectionRefusedError("refused"))):
                    list(tools._download(source, self.home / "tool"))

    def test_one_change_at_a_time(self):
        with tools.alone(), self.assertRaisesRegex(ValueError, "Another window"):
            tools.remove("emulator")

    def test_every_system_has_pinned_archives(self):
        for tool in tools.TOOLS.values():
            for part in tool.parts:
                self.assertEqual(len(part.archives), 4)
                for source in part.archives.values():
                    self.assertRegex(source.sha256, "^[0-9a-f]{64}$")
                    self.assertTrue(source.url.startswith("https://") and source.size > 1 << 20)
