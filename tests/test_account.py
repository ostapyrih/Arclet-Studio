"""Account and server builds against a fake CLI: events, not blocking calls."""
import io
import json
from pathlib import Path
import queue
import tempfile
import unittest
from unittest.mock import patch
from urllib.error import HTTPError

from arclet_studio import account
from arclet_studio.core import Core


class CLI:
    DEFAULT_NETWORK = "https://example.test"
    token = None
    answer = None

    def origin(self, value):
        return value

    def CredentialStore(self, base):
        return self

    def read(self):
        return self.token

    def login(self, base, store, show, pause):
        show(base + "/developer/cli/", "12AB34CD")
        pause(0 if self.answer is not None else 60)
        self.token = "t" * 64
        return "Author"

    def logout(self, base, store):
        self.token = None

    def get(self, base, path, **headers):
        self.asked = path, headers
        if isinstance(self.answer, int):
            raise HTTPError(base, self.answer, "", {}, io.BytesIO(b"no"))
        return io.BytesIO(json.dumps(self.answer).encode())


class AccountTest(unittest.TestCase):
    def setUp(self):
        self.cli, self.events = CLI(), queue.Queue()
        self.core = Core(self.events.put)
        self.addCleanup(self.core.close)
        for target, value in ((account, "cli"), (account.Account, "digest")):
            mock = patch.object(target, value, return_value=self.cli if value == "cli" else "d1")
            mock.start()
            self.addCleanup(mock.stop)
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = Path(folder.name)
        (self.root / "game.json").write_text('{"id":"demo","version":"1.2.3","sdk":"0.2.1"}')

    def call(self, name):
        return self.core.methods()[name]()

    def event(self):
        return self.events.get(timeout=5)

    def test_sign_in_and_out(self):
        self.cli.answer = {}
        self.assertEqual(self.call("account.state"), dict(signedIn=False, waiting=False))
        self.assertEqual(self.call("account.login"), {})
        self.assertEqual(self.event(), dict(event="account", signedIn=False, waiting=True,
                                            url="https://example.test/developer/cli/", code="12AB34CD"))
        self.assertEqual(self.event(), dict(event="account", waiting=False, signedIn=True, account="Author"))
        self.assertTrue(self.call("account.state")["signedIn"])
        self.call("account.logout")
        self.assertFalse(self.event()["signedIn"])

    def test_give_up(self):
        self.call("account.login")
        self.event()
        self.assertTrue(self.call("account.state")["waiting"])
        self.call("account.login")  # the same sign-in goes on
        self.call("account.cancel")
        self.assertEqual(self.event(), dict(event="account", waiting=False, signedIn=False))
        self.assertTrue(self.events.empty())

    def test_release(self):
        self.core.root = self.root
        self.cli.token = "t" * 64
        self.cli.answer = dict(source_digest="d2", targets=[
            dict(target="esp32", status="built", attempt=1, bytes=9, sha512="ab", compiler="gcc"),
            dict(target="esp32s3", status="failed", attempt=1, error="no")])
        self.call("release.status")
        got = self.event()
        self.assertEqual(got["targets"], [dict(target="esp32", status="built", bytes=9, sha512="ab"),
                                          dict(target="esp32s3", status="failed", error="no")])
        self.assertTrue(got["changed"])
        self.assertEqual((got["game"], got["version"]), ("demo", "1.2.3"))
        self.assertEqual(self.cli.asked, ("/api/v1/developer/releases/demo/1.2.3",
                                          {"Authorization": "Bearer " + "t" * 64}))
        self.assertNotIn("t" * 64, json.dumps(got))
        for code, targets, out in ((404, [], None), (401, None, True), (503, None, None)):
            self.cli.answer = code
            self.call("release.status")
            got = self.event()
            self.assertEqual((got.get("targets"), got.get("signedOut")), (targets, out))
            self.assertEqual("reason" in got, code != 404)

    def test_without_cli_or_store(self):
        with patch.object(account, "cli", side_effect=ValueError("Install Arclet CLI")):
            self.assertIn("Install", self.call("account.state")["unavailable"])


if __name__ == "__main__":
    unittest.main()
