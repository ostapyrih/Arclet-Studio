import json
from pathlib import Path
import tempfile
import unittest

from arclet_studio.core import Core
from arclet_studio.database import configuration, Database
from arclet_studio.database_bridge import BODY, HEADER, pump


class DatabaseTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.fixture = json.loads((Path(__file__).parent / "parity/cases.json").read_bytes())
        self.store = Database(self.root / "test.sqlite", self.fixture["collections"])
        self.addCleanup(self.store.db.close)

    def test_network_cases(self):
        for player, method, name, schema, revision, value, status in self.fixture["cases"]:
            with self.subTest(player=player, method=method, name=name, value=value):
                actual = self.store.request(player, method.lower(), name, "item", schema, revision, value.encode())
                self.assertEqual(actual[0], status)

    def test_wire_limit_cancellation_and_readback(self):
        slot = bytearray(BODY + 4096)
        slot[18:22] = b"team"
        slot[67:71] = b"item"
        doc = b'{"value": "' + b'x' * 4083 + b'"}'
        self.assertEqual(len(doc), 4096)
        slot[BODY:] = doc
        events = []

        def exchange(method, size, cancel=False):
            slot[0:3] = bytes([1, cancel, method])
            HEADER.pack_into(slot, 4, int(method == 2), 0, size)
            pump(slot, self.store, 1, lambda event, **data: events.append(data))
            self.assertEqual(slot[0], 2)
            return int.from_bytes(slot[116:120], "little", signed=True)

        self.assertEqual(exchange(2, 4097), -98)
        self.assertEqual(exchange(2, 4096, True), -95)
        self.assertEqual(exchange(1, 0), 404)
        self.assertEqual(exchange(2, 4096), 204)
        slot[BODY:] = bytes(4096)
        self.assertEqual(exchange(1, 0), 200)
        self.assertEqual(slot[BODY:], doc)
        self.assertNotIn("item", str(events))
        self.assertNotIn("value", str(events))

    def test_import_and_project_reset(self):
        core = Core(lambda _: None)
        self.addCleanup(core.close)
        for name in ("one", "two"):
            root = self.root / name
            config = root / "studio"
            config.mkdir(parents=True)
            (root / "game.json").write_text(json.dumps({
                "id": "sample", "sdk": "0.2.11", "uses": {"features": ["cloud-database"]}}))
            (config / "database.json").write_text(json.dumps({"collections": {
                "data": {"scope": "private", "rules": "rules.json"}}}))
            (config / "rules.json").write_text('{"version":1,"create":"isOwner","read":true}')
            core.open(root)
            self.assertEqual(core.database_request("put", "data", "item", 1, document="{}")["code"], 204)
        core.reset()
        self.assertEqual(core.database_request("get", "data", "item")["code"], 404)
        core.open(self.root / "one")
        self.assertEqual(core.database_request("get", "data", "item")["code"], 200)
        core.choose(2)
        self.assertEqual(core.database_request("get", "data", "item")["code"], 404)
        core.environment_set("Development")
        with self.assertRaises(ValueError):
            core.database_request("get", "data", "item")
        with self.assertRaises(ValueError):
            core.reset()

    def test_reject_bad_policy_and_seed(self):
        studio = self.root / "studio"
        studio.mkdir()
        for rule in ('{"version":1,"read":true,"read":false}', '{"version":1,"read":"unknown"}',
                     '{"version":1,"read":{"or":[true]}}', '{"version":1,"validate":{"file":{}}}',
                     '{"version":1,"validate":{"fields":{"n":{"type":"number","min":9,"max":1}}}}',
                     '"../test.sqlite"'):
            (studio / "database.json").write_text(
                '{"collections":{"data":{"scope":"shared","rules":' + rule + '}}}')
            with self.assertRaisesRegex(ValueError, "Invalid studio/database.json"):
                configuration(self.root)
