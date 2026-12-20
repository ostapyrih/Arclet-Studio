import json
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest import TestCase

from arclet_studio.achievements import Achievements, declarations
from arclet_studio.core import Core


class Awards(TestCase):
    def setUp(self):
        folder = TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = Path(folder.name)
        self.path = self.root / "awards.sqlite"
        self.store = self.open_store()

    def open_store(self, player=1):
        obj = Achievements(self.path, {"win": 5}, player)
        self.addCleanup(obj.db.close)
        return obj

    def test_persistent_reconnect_and_repeat(self):
        store = self.store
        self.assertEqual(store.report("win", 5, 2)[0], 0)
        store.state(online=False)
        self.assertEqual(store.report("win", 5, 5)[0], 1)
        restarted = self.open_store()
        for value in (1, 5):
            status, details = restarted.report("win", 5, value)
            self.assertEqual(status, 0)
            self.assertTrue(details["duplicate"] and details["pending"])
        before = restarted.state(sync=True)
        self.assertEqual(before["applied"], 0)
        self.assertEqual(before["items"][0]["synced"], 2)
        after = restarted.state(online=True, sync=True)
        self.assertEqual(after["applied"], 1)
        self.assertEqual(after["items"][0]["synced"], 5)
        self.assertEqual(restarted.state(sync=True)["applied"], 0)
        self.assertFalse(self.open_store(2).state()["items"][0]["unlocked"])

    def test_reject_invalid_or_changed_goals(self):
        for args in (("bad", 5, 0), ("win", 6, 1), ("win", 5, -1), ("win", 5, 6), ("win", 5, True)):
            self.assertEqual(self.store.report(*args), (-1, {}))
        self.assertIsNone(self.store.state()["items"][0]["synced"])
        self.store.report("win", 5, 1)
        self.store.goals = {"win": 3}
        self.assertEqual(self.store.report("win", 3, 3)[0], -1)

    def test_local_only(self):
        core = Core(lambda _: None)
        self.addCleanup(core.close)
        core.environment_set("Development")
        for name in ("list", "sync", "connection"):
            with self.assertRaises(ValueError):
                core.achievement_state(name, False)
        item = {"id": "win", "title": "Win"}
        (self.root / "game.json").write_text(json.dumps({"achievements": [item, item]}))
        with self.assertRaises(ValueError):
            declarations(self.root)
