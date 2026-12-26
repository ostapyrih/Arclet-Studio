import json
from pathlib import Path
import tempfile
from unittest import TestCase
from unittest.mock import patch

from arclet_studio.core import Core
from arclet_studio.rpc import handle


class ProtocolTest(TestCase):
    def setUp(self):
        self.events = []
        self.core = Core(self.events.append)
        self.addCleanup(self.core.close)
        work = tempfile.TemporaryDirectory()
        self.addCleanup(work.cleanup)
        self.path = Path(work.name)
        self.manifest = self.path / "game.json"
        self.manifest.write_text('{"id":"test","sdk":"0.2.11"}')

    def request(self, method, **params):
        return handle(self.core.methods(), json.dumps(dict(jsonrpc="2.0", method=method, id=1, params=params)))

    def test_errors_batch_and_notification(self):
        methods = self.core.methods()
        self.assertEqual(handle(methods, b"{")["error"]["code"], -32700)
        self.assertEqual(handle(methods, b"[]")["error"]["code"], -32600)
        self.assertEqual(self.request("unknown")["error"]["code"], -32601)
        self.assertEqual(self.request("project.open")["error"]["code"], -32602)
        replies = handle(methods, b'[{"jsonrpc":"2.0","method":"player.add"},'
                                  b'{"jsonrpc":"2.0","id":null,"method":"core.state"}]')
        self.assertEqual(len(replies), 1)
        self.assertEqual(replies[0]["result"]["players"], [1, 2])

    def test_local_players_reset_and_development_gate(self):
        core = self.core
        core.add()
        core.choose(2)
        save = Path(core.data.name) / "save"
        save.write_bytes(b"test")
        core.reset()
        self.assertFalse(save.exists())
        self.assertEqual(core.player, 2)
        core.environment_set("Development")
        for method in ("player.add", "data.reset", "session.start"):
            self.assertIn("error", self.request(method))
        self.assertIsNone(core.state()["player"])
        self.assertEqual(core.environment_set("Local")["player"], 2)

    def test_missing_sdk_cannot_corrupt_pin(self):
        self.core.open(self.path)
        before = self.manifest.read_bytes()
        with patch("arclet_sdk.sdk_root", side_effect=ValueError("not installed")):
            self.assertIn("error", self.request("sdk.select", version="9.9.9"))
        self.assertEqual(before, self.manifest.read_bytes())

    def test_stale_id_cannot_stop_next_operation(self):
        self.core.open(self.path)
        with patch("arclet_studio.core.Job") as job:
            active = job.return_value
            active.number = 1
            active.proc.poll.return_value = None
            active.reader.is_alive.return_value = True
            self.request("project.build")
            self.assertEqual(self.request("player.add")["error"]["code"], -32001)
            self.assertIn("error", self.request("session.stop", operation=0))
            active.stop.assert_not_called()
            callback = job.call_args.args[2]
            callback(dict(event="finished", private="sensitive"))
            self.assertEqual(self.events[0]["operation"], 1)
            self.assertNotIn("private", self.core.log_list()[0])
            self.core.environment_set("Development")
            active.stop.assert_called_once()
            self.assertEqual(self.core.log_list(), [])
