import base64
import json
from pathlib import Path
import tempfile
from unittest import TestCase
from unittest.mock import patch

from arclet_studio import database
from arclet_studio.core import Core
from arclet_studio.database import configuration


class Storage(TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        (self.root / "game.json").write_text(json.dumps({
            "sdk": "0.2.11", "id": "test", "requires": {"features": ["cloud-database", "cloud-files"]}}))
        (self.root / "studio").mkdir()
        rules = {"version": 1, "read": "isOwner", "create": "isOwner", "update": "isOwner", "delete": "isOwner"}
        private = {"scope": "private", "rules": rules}
        self.config = {"collections": {"private": private, "shared": {
            "scope": "shared", "rules": {"version": 1, "read": "signedIn"}}}}
        (self.root / "studio/database.json").write_text(json.dumps(self.config))
        rules["validate"] = {"file": {"maxBytes": 32}}
        self.path = self.root / "studio/storage.json"
        self.path.write_text(json.dumps(self.config))
        self.core = Core(lambda _: None)
        self.addCleanup(self.core.close)
        self.core.open(self.root)

    def put(self, data, revision=0, collection="private"):
        return self.core.storage_request("put", collection, "key", 1, revision, base64.b64encode(data).decode())

    def test_isolated_binary_revision_and_reset(self):
        core = self.core
        self.assertEqual(core.database_request("put", "private", "key", 1, document="{}")["code"], 204)
        created = self.put(b"\0")
        self.assertEqual(created["code"], 204)
        self.assertEqual(self.put(b"\xff", created["revision"])["code"], 204)
        self.assertEqual(self.put(b"\0", created["revision"])["code"], 409)
        self.assertEqual(core.database_request("get", "private", "key")["document"], "{}")
        self.assertEqual(core.storage_request("get", "private", "key")["data"], "/w==")
        core.choose(2)
        self.assertEqual(core.storage_request("get", "private", "key")["code"], 404)
        self.assertEqual(self.put(b"x", collection="shared")["code"], 403)
        core.reset()
        core.choose(1)
        self.assertEqual(core.storage_request("get", "private", "key")["code"], 404)
        self.assertEqual(core.database_request("get", "private", "key")["code"], 404)

    def test_limits_and_denials(self):
        for size, code in ((0, -98), (4097, 400), (33, 400), (32, 204)):
            self.assertEqual(self.put(bytes(size))["code"], code)
        with self.assertRaises(ValueError):
            self.core.storage_request("put", "private", "key", 1, data="!invalid!")
        self.core.environment_set("Development")
        with self.assertRaises(ValueError):
            self.put(b"secret")
        with self.assertRaises(ValueError):
            self.core.launch("usb", port="mono")

    def test_owner_quota_and_revision_update(self):
        # The volume of a player counts, not the number of objects.
        with patch.dict(database.VOLUME, {True: (3000, 1000)}):
            for i in range(3):
                result = self.core.storage_request("put", "private", str(i), 1, data="AA==")
                self.assertEqual(result["code"], 204)
            self.assertEqual(self.put(b"x")["code"], 429)
            self.assertEqual(self.core.storage_request("put", "private", "2", 1, result["revision"], "AQ==")["code"], 204)
        self.core.choose(2)
        self.assertEqual(self.put(b"x")["code"], 204)

    def test_mime_restrictions_fail_closed(self):
        self.config["collections"]["private"]["rules"]["validate"]["file"]["contentTypes"] = ["text/plain"]
        self.path.write_text(json.dumps(self.config))
        with self.assertRaises(ValueError):
            configuration(self.root, "storage")
