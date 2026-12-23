from contextlib import nullcontext
import hashlib
import io
import json
from pathlib import Path
import subprocess
import sys
import tempfile
from unittest import TestCase
from unittest.mock import patch, Mock
from urllib.error import HTTPError

from arclet_studio import players
from arclet_studio.account import server_key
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

    def test_server_key(self):
        # studio-check-match 0.1.2 as Arclet Network built it on 23 December 2026.
        digest = ("1d057eedb7e00db48b39c50d381a839c6f61a682150d0f07b15fa4cfccc64ccb"
                  "61806e153e106297a3e7451bdc68e6c588f09063ffe8904a8055466327aa1db0")
        self.assertEqual(server_key(digest)[:8], "6ecd1c25")

    def test_requires_the_protocol_before_upload(self):
        for greeting in ([b"[studio] ready breadboard-mono"], [b"[studio] ready studio-s3"]):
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

    def test_capabilities_said_before_ready_count(self):
        conn = Mock()
        conn.readline.side_effect = [b"[studio] send 0 3", b"[studio] verified game 0"]
        self.assertEqual(deploy(conn, None, b"abc", development=(b"V3", b"verified game "),
                                ready=b"ready studio-s3", said={"[dev] database-v1"}), (b"", 1))

    def test_player_signs_in_without_leaving_a_trace(self):
        key, token, lines = b"ab" * 32, "cd" * 32, []
        conn = Mock()
        conn.readline.side_effect = [b"[net] x", b"[studio] player 1 " + key, b"[studio] player ready"]
        with patch("arclet_studio.players.request", return_value=dict(token=token, nick="Player2_0a0b0c0d")) as ask:
            players.sign_in(conn, None, 2)
        ask.assert_called_once_with(2, dict(device=hashlib.sha256(key).hexdigest(), slot=1))
        lines = [c.args[0] for c in conn.write.call_args_list]
        self.assertEqual(lines, [b"j?\n", b"j1" + token.encode() + b" Player 2\n"])
        for replies, error in (([b"[studio] rejected: every player"], "own profile"),
                               ([b"[studio] player 0 " + key, b"[studio] rejected: test player"], "did not take")):
            conn.readline.side_effect = replies
            with patch("arclet_studio.players.request", return_value=dict(token=token)), self.assertRaisesRegex(ValueError, error):
                players.sign_in(conn, None, 1)
        conn.readline.side_effect = [b"[studio] player own"]
        players.sign_out(conn, None)

    def test_player_needs_the_developer(self):
        with patch("arclet_studio.account.Account.store") as store:
            module, credentials = Mock(), Mock()
            store.return_value = module, "https://network", credentials
            credentials.read.return_value = None
            with self.assertRaisesRegex(ValueError, "Sign in"):
                players.request(1, dict(device="", slot=0))
            module.send.assert_not_called()
            credentials.read.return_value = "secret"
            module.send.side_effect = HTTPError("u", 401, "secret", {}, io.BytesIO())
            with self.assertRaisesRegex(ValueError, "developer account"):
                players.request(1, dict(device="", slot=0))
            module.send.side_effect = HTTPError("u", 409, "", {}, io.BytesIO(b"another account"))
            with self.assertRaisesRegex(ValueError, "HTTP 409: another account"):
                players.request(1, dict(device="", slot=0))
            module.send.side_effect = None
            module.send.return_value = nullcontext(None)
            players.reset()
            self.assertEqual([c.args[1:4] for c in module.send.call_args_list[-2:]],
                             [(f"/api/v1/developer/test-players/{n}", "DELETE", None) for n in (1, 2)])

    def test_a_virtual_console_says_why_it_did_not_start(self):
        code = ("import sys; from arclet_studio import worker\n"
                "def perform(params, emit): raise ValueError('Development needs a newer Arclet OS on Kodeck')\n"
                "worker.perform = perform; worker.main()")
        for target, reason in (("qemu", "Development needs a newer Arclet OS on Kodeck"),
                               ("usb", "Development connection or verification failed")):
            request = json.dumps(dict(method="session.start", target=target, development="game")) + "\n"
            out = subprocess.run([sys.executable, "-c", code], input=request, capture_output=True, text=True, timeout=60).stdout
            event = json.loads(out)
            self.assertEqual(event["event"], "failed")
            self.assertIn(reason, event["reason"])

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
                    patch("arclet_studio.core.projects.devices", return_value={"ports": [dict(port="mono", name="Mono")]}):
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
