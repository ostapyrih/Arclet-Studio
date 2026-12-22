from contextlib import nullcontext
import hashlib
from pathlib import Path
import tempfile
from unittest import TestCase
from unittest.mock import patch, Mock

from arclet_studio.core import Core
from arclet_studio.run import deploy, DevelopmentError, development_header
from arclet_studio.worker import native


class Development(TestCase):
    def test_binds_header_to_signed_bytes_and_project(self):
        blob = b"gameARSG" + bytes(68)
        with tempfile.TemporaryDirectory() as folder, patch("arclet_sdk.home", return_value=Path(folder)), \
                patch("arclet_compat.parse") as parse:
            (Path(folder) / "keys").mkdir()
            (Path(folder) / "keys/dev.pub").write_text("0" * 64)
            parsed = parse.return_value
            parsed.body_end = 4
            parsed.info.return_value = dict(id="game", version=(0, 1, 0), kind="game", panels=["mono"],
                                            arch=["esp32"], permissions=["cloud-database"])
            header, proof = development_header(blob, "game", "0.1.0")
            digest = hashlib.sha512(blob).hexdigest()
            self.assertEqual(header, f"V76 {'0'*64} {digest}\n".encode())
            self.assertEqual(proof, f"verified game 256 {digest} ".encode())
            for args in ((blob, "other", "0.1.0"), (blob, "game", "0.2.0"), (blob[:-1], "game", "0.1.0")):
                with self.assertRaises(DevelopmentError):
                    development_header(*args)

    def test_requires_mono_and_protocol_before_upload(self):
        for greeting in ([b"[studio] ready breadboard-mono"],
                         [b"[dev] database-v1", b"[studio] ready heltec-v3"]):
            conn = Mock()
            conn.readline.side_effect = greeting
            with self.assertRaises(DevelopmentError):
                deploy(conn, None, b"abc", development=(b"V3", b"proof "))
            conn.write.assert_not_called()

    def test_database_firmware_cannot_accept_files(self):
        conn = Mock()
        conn.readline.side_effect = [b"[dev] database-v1", b"[studio] ready breadboard-mono"]
        with self.assertRaises(DevelopmentError):
            deploy(conn, None, b"abc", development=(b"Z3", b"verified-files game "))
        conn.write.assert_not_called()

    def test_no_fallback_after_upload(self):
        for reply in (b"denied 403", b"launch game", b"verified wrong 0", b"verified game 4"):
            conn = Mock()
            conn.readline.side_effect = [b"[dev] database-v1", b"[studio] ready breadboard-mono",
                                         b"[studio] send 0 3", b"[studio] " + reply]
            with self.assertRaises(DevelopmentError):
                deploy(conn, None, b"abc", development=(b"V3", b"verified game "))
            self.assertEqual([x.args[0] for x in conn.write.call_args_list], [b"V3", b"abc", b"qO"])

    def test_usb_inspector(self):
        self.check_usb("database", "cloud-database", b"V3", b"verified game ", b"db", b"database-v1")
        self.check_usb("storage", "cloud-files", b"Z3", b"verified-files game ", b"files", b"files-v1")

    def check_usb(self, service, feature, header, proof, tag, capability):
        core = Core(lambda event: None)
        self.addCleanup(core.close)
        core.environment_set("Development")
        with tempfile.TemporaryDirectory() as folder:
            core.root = Path(folder)
            (core.root / "build").mkdir()
            (core.root / "build/game.development.arc").write_bytes(b"abc")
            with patch("arclet_studio.core.Job") as job, patch("arclet_studio.core.sdk.Project.open") as project, \
                    patch("arclet_studio.core.sdk.metadata", return_value={"version": "0.1.0", "requires": {"features": [feature]}}), \
                    patch("arclet_studio.core.projects.devices", return_value={"ports": ["mono"]}):
                project.return_value.id = "game"
                for target in ("qemu", "host"):
                    with self.assertRaises(ValueError):
                        core.launch(target)
                core.launch("usb", port="mono")
                _, params, event = job.call_args.args
                conn = Mock()
                conn.readline.side_effect = [
                    b"[dev] " + capability, b"[studio] ready breadboard-mono", b"[studio] send 0 3",
                    b"[studio] " + proof + b"1", b"[studio-" + tag + b"] begin 2 20", b"[studio-" + tag + b"] end 409 0",
                    b"[studio-" + tag + b"] begin 1 0 secret", b"[studio-" + tag + b"] end 200 30",
                    b"[studio-" + tag + b"] begin 1 0", b"[studio-" + tag + b"] end 200 30", b"[studio] exit 0"]
                with patch("arclet_studio.run.console", return_value=nullcontext(conn)), \
                        patch("arclet_studio.devconsole.boot"), patch("arclet_studio.worker.pipe_read", return_value=None), \
                        patch("arclet_studio.run.development_header", return_value=(header, proof)), \
                        patch("arclet_compat.parse") as parse:
                    parse.return_value.info.return_value = {"permissions": [feature]}
                    self.assertEqual(native(params, lambda name, **data: event(dict(event=name, **data))), 0)
                rows = core.inspector.records("Player 2", service)
                self.assertEqual([(r["action"], r["code"], r["build"], r["source"]) for r in rows],
                                 [("put", 409, "usb", "server"), ("get", 200, "usb", "server")])
                self.assertEqual(rows[1]["receivedBytes"], 30)
                self.assertEqual(rows[0]["reason"], "conflict")
                self.assertNotIn("secret", str(core.log_list()))
                core.job = None
