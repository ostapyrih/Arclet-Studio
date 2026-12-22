"""What the local services hold, read without a trace in the request history."""
import json
from pathlib import Path
import tempfile
import unittest

from arclet_studio.core import Core

RULES = {"version": 1, "read": "isOwner", "create": "isOwner"}


class ServicesTest(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = Path(folder.name)
        (self.root / "studio").mkdir()
        (self.root / "studio/database.json").write_text(json.dumps({"collections": {"bag": {
            "scope": "private", "rules": RULES, "seed": [{"player": 1, "key": "wallet", "document": {"coins": 5}}]}}}))
        (self.root / "studio/storage.json").write_text(json.dumps({"collections": {"art": {"scope": "private", "rules": RULES}}}))
        self.meta(achievements=[dict(id="first", title="First step", goal=3)], uses={"features": ["cloud-database", "cloud-files"]})
        self.core = Core(lambda event: None)
        self.addCleanup(self.core.close)
        self.core.open(self.root)
        self.read = self.core.methods()["services.read"]

    def meta(self, **fields):
        (self.root / "game.json").write_text(json.dumps(dict(id="demo", version="1.0.0", type="native", name="Demo", **fields)))

    def test_overview_names_every_service(self):
        rows = {r["service"]: r for r in self.read()["services"]}
        self.assertEqual([n for n in rows if rows[n]["declared"]], ["database", "storage", "achievements"])
        self.assertIn("Development", rows["database"]["environments"])
        self.assertIn("Development", rows["runtime"]["environments"])
        self.assertNotIn("Development", rows["achievements"]["environments"])
        self.meta(server=["server.cpp"], sessions=dict(wasm=True, max_players=2, relay=True))
        rows = {r["service"]: r["declared"] for r in self.read()["services"]}
        self.assertEqual([n for n in rows if rows[n]], ["matchmaking", "runtime"])
        self.assertEqual(self.read("runtime")["sessions"]["max_players"], 2)
        self.assertEqual(self.read("matchmaking")["sessions"]["max_players"], 2)

    def test_contents(self):
        bag, = self.read("database")["collections"]
        self.assertEqual((bag["name"], bag["count"], bag["allowed"]), ("bag", 1, ["read", "create"]))
        self.assertEqual(json.loads(bag["items"][0]["document"]), {"coins": 5})
        self.assertEqual(bag["items"][0]["player"], 1)
        self.core.storage_request("put", "art", "map", 1, 0, "AP8=")
        item, = self.read("storage")["collections"][0]["items"]
        self.assertEqual((item["key"], item["bytes"]), ("map", 2))
        self.assertNotIn("document", item)
        got = self.read("achievements")
        self.assertEqual((got["items"][0]["title"], got["items"][0]["goal"], got["online"]), ("First step", 3, True))
        self.assertEqual(len(self.core.inspector.records()), 1)  # only the write

    def test_development_shows_no_local_data(self):
        self.core.environment_set("Development")
        self.assertEqual(self.read()["environment"], "Development")
        with self.assertRaises(ValueError):
            self.read("database")
        self.core.environment_set("Local")
        for name in ("matchmaking", "nothing"):
            with self.assertRaises(ValueError):
                self.read(name)


if __name__ == "__main__":
    unittest.main()
