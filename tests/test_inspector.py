import json
from pathlib import Path
from unittest import TestCase
from unittest.mock import patch
from urllib.error import HTTPError, URLError

from arclet_studio.core import Core
from arclet_studio.rpc import handle
from arclet_studio.worker import perform, sync_failure


class InspectorTest(TestCase):
    def setUp(self):
        self.events = []
        self.core = Core(self.events.append)
        self.addCleanup(self.core.close)
        self.trace = self.core.inspector
        self.tags = dict(operation=1, environment="Local", player=2, private="secret")

    def rpc(self, method, **params):
        return handle(self.core.methods(), json.dumps(dict(jsonrpc="2.0", id=1, method=method,
                                                           params=params)))["result"]

    def begin(self, action="get"):
        return self.trace.begin(self.tags, "host", "database", action)

    def test_interleaving_and_filtered_export(self):
        self.rpc("inspector.subscribe")
        first = self.begin()
        second = self.begin("put")
        self.trace.transfer(second, 4096, 0)
        self.trace.finish(second, 409)
        self.trace.finish(first, 200)
        self.trace.finish(second, 200)
        self.assertEqual([e["requestId"] for e in self.events], [first, second, second, first])
        self.assertEqual(self.events[2]["reason"], "conflict")
        self.assertEqual(self.events[2]["sentBytes"], 4096)
        self.assertGreaterEqual(self.events[2]["durationUs"], 0)
        self.assertEqual(self.rpc("inspector.list", player="Player 1"), [])
        self.assertEqual(self.rpc("inspector.list", service="storage"), [])
        rows = self.rpc("inspector.export", service="database", player="Player 2")["requests"]
        self.assertEqual(len(rows), 2)
        self.assertNotIn("secret", json.dumps([rows, self.events]))
        self.rpc("inspector.subscribe", enabled=False)
        self.trace.finish(self.begin(), -95)
        self.assertEqual(len(self.events), 4)

    def test_bounded_reset_and_stale_completion(self):
        for i in range(260):
            self.trace.finish(self.begin(), 403)
        self.assertEqual(len(self.trace.records()), 256)
        stale = self.begin()
        self.core.reset()
        self.trace.finish(stale, 200)
        self.assertEqual(self.trace.records(), [])
        self.assertGreater(self.begin(), stale)
        self.core.environment_set("Development")
        self.assertEqual(self.trace.records(), [])

    def test_error_allowlist(self):
        self.trace.subscribe()
        for code, source, reason in [
            (-98, "sdk", "invalid"), (-95, "cancelled", "cancelled"), (-96, "transport", "offline"),
            (403, "server", "forbidden"), ("disconnected", "transport", "disconnected"),
            ({"document": "secret"}, "sdk", "failed"), ("Bearer secret", "sdk", "failed")
        ]:
            ident = self.begin()
            self.trace.transfer(ident, "secret", {"token": "secret"})
            self.trace.finish(ident, code)
            row = self.events[-1]
            self.assertEqual((row["source"], row["reason"]), (source, reason))
            self.assertIsNone(row["sentBytes"])
        self.assertNotIn("secret", json.dumps([self.events, self.trace.export()]))
        self.assertEqual(sync_failure(HTTPError("private", 409, "secret", {}, None)), 409)
        self.assertEqual(sync_failure(URLError("secret")), "disconnected")
        self.assertEqual(sync_failure(TimeoutError("secret")), "timeout")
        self.assertEqual(sync_failure(ValueError("conflict on secret")), "conflict")
        with self.assertRaises(ValueError):
            self.begin("secret")

    @patch("arclet_studio.worker.validate", return_value={})
    @patch("arclet_studio.worker.provider")
    @patch("arclet_studio.core.projects.provider")
    @patch("arclet_studio.core.Job")
    def test_real_worker_boundary(self, job, provider, worker_provider, validate):
        def sync(root, *, on_exchange, **options):
            on_exchange(2, 60, 200)
            on_exchange(10, 4, 200)
            return {"runtime": True}

        worker_provider.return_value.load.return_value = sync
        self.core.root = Path("private")
        self.rpc("inspector.subscribe")
        with patch("arclet_sdk.metadata", return_value={"version": "1.2.3"}):
            self.rpc("project.sync")
        _, params, callback = job.call_args.args
        result = perform(params, lambda event, **data: callback(dict(event=event, **data)))
        callback(dict(event="finished", **result))
        row, = self.rpc("inspector.list")
        self.assertEqual(row["buildVersion"], "1.2.3")
        self.assertEqual((row["sentBytes"], row["receivedBytes"], row["code"]), (12, 64, 200))
        self.assertEqual([e["event"] for e in self.events], ["inspector", "inspector", "finished"])
        self.assertNotIn("private", json.dumps(self.events))
        self.assertNotIn("outcome", self.events[-1])
