import json
import unittest
from unittest.mock import patch

from arclet_studio.core import Core
from arclet_studio.profiler import distribution


class ProfileTest(unittest.TestCase):
    def setUp(self):
        self.core = Core(lambda _: None)
        self.addCleanup(self.core.close)
        self.core.root = "fixture"
        meta = patch("arclet_studio.profiler.sdk.metadata", return_value={"id":"example","version":"0.1.0"})
        meta.start()
        self.addCleanup(meta.stop)
        self.profile = self.core.profiler

    def test_select_compare_export(self):
        self.assertEqual(distribution(range(1,101)), dict(p50=50,p95=95,p99=99,max=100))
        for cost in (20, 25):
            self.profile.start()
            run = self.profile.active()
            for inst in (1,2):
                run.add(dict(action="rpc", method="private", instance=inst, player=8, atMs=inst*1000,
                             requestId=12, serverUs=cost*inst, memoryBytes=131072))
            self.profile.control("pause")
            run.add(dict(action="tick",instance=1,atMs=2500))
            self.profile.control("resume")
            run.add(dict(action="tick",instance=2,atMs=2500,serverUs=5500))
            self.profile.control("stop")
        result = self.profile.read(startMs=2000,endMs=3000)
        self.assertEqual(len(result["samples"]),2)
        self.assertEqual(result["summary"]["overBudget"],1)
        self.assertIsNone(result["summary"]["cpuUs"])
        self.assertEqual(self.profile.compare(1,2,1,rpc="private")["delta"]["serverUs"]["p95"],5)
        runs = self.profile.list()["runs"]
        self.assertEqual([(r["run"], r["calls"], r["stopped"], r["durationMs"]) for r in runs],
                         [(1, 2, True, 2500), (2, 2, True, 2500)])
        for word in ('"player"', "private", "requestId"):
            self.assertNotIn(word,json.dumps(self.profile.export()))

    def test_development_takes_the_build_the_server_holds(self):
        self.core.environment_set("Development")
        with self.assertRaisesRegex(ValueError, "Upload this version"):
            self.profile.start()
        self.core.account.held = dict(path="fixture", version="0.1.0", source="b"*128)
        with (patch("arclet_studio.account.sdk.metadata", return_value={"id": "example", "version": "0.1.0"}),
              patch.object(self.core.account, "store", return_value=(None, "https://example.org", None)),
              patch("arclet_studio.profiler.remote", return_value=dict(capture="c", cursor=0, lost=0, points=[]))):
            self.profile.start()
        run = self.profile.active()
        self.assertEqual((run.network, run.digest), ("https://example.org", "b"*128))

    def test_development_probe_and_revocation(self):
        self.core.environment_set("Development")
        response = dict(capture="hidden",cursor=0,lost=0,points=[])
        with patch("arclet_studio.profiler.remote",return_value=response) as remote:
            self.profile.start(network="https://example.org",buildSHA512="a"*128)
            remote.return_value = dict(action="rpc",atMs=11,serverUs=10,queueUs=-1,failed=False)
            req = self.profile.probe("health")
            self.assertEqual(req["requestId"],self.core.inspector.records()[0]["requestId"])
            remote.return_value = dict(response, cursor=1,points=[dict(action="tick",atMs=12,instance=3,
                cpuUs=1,serverUs=2, secret="hidden")])
            rows = self.profile.export()
            self.assertNotIn("hidden",json.dumps(rows))
            self.assertIsNone(rows["samples"][0]["queueUs"])
            remote.side_effect=ValueError("denied")
            with self.assertRaisesRegex(ValueError,"denied"):
                self.profile.read()
            with self.assertRaisesRegex(ValueError,"denied"):
                self.profile.control("stop")
            self.assertIsNone(self.profile.active())
