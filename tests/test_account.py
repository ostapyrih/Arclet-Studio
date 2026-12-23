"""Account and server builds against a fake CLI: events, not blocking calls."""
import queue
import unittest
from unittest.mock import patch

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



class AccountTest(unittest.TestCase):
    def setUp(self):
        self.cli, self.events = CLI(), queue.Queue()
        self.core = Core(self.events.put)
        self.addCleanup(self.core.close)
        mock = patch.object(account, "cli", return_value=self.cli)
        mock.start()
        self.addCleanup(mock.stop)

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

    def test_projects_belong_to_the_window(self):
        from arclet_studio import agent
        self.assertIn("account.projects", agent.PRIVATE)
        for name in ("create", "sync", "upload", "rebuild", "submit", "queue"):
            self.assertIs(agent.POLICY["release." + name], agent.ALWAYS)

    def test_without_cli_or_store(self):
        with patch.object(account, "cli", side_effect=ValueError("Install Arclet CLI")):
            self.assertIn("Install", self.call("account.state")["unavailable"])


if __name__ == "__main__":
    unittest.main()
