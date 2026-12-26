import base64
import io
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import threading
import time
import unittest
from unittest.mock import patch

from arclet_studio import agent, files, mcp
from arclet_studio.core import Core
from arclet_studio.rpc import handle
from arclet_studio.worker import console, problems


class AgentTest(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.home = Path(temp.name).resolve()
        env = patch.dict(os.environ, ARCLET_HOME=str(self.home / "home"))
        env.start()
        self.addCleanup(env.stop)
        self.root = self.home / "game"
        self.root.mkdir()
        (self.root / "game.json").write_text('{"id":"game","sdk":"0.2.11"}')
        (self.root / "main.cpp").write_bytes(b"int x;\n")
        self.events = []
        self.core = Core(self.event)
        self.addCleanup(self.core.close)
        self.core.open(str(self.root))

    def event(self, data):
        self.events.append(data)
        if data["event"] == "confirm" and "method" in data:
            threading.Thread(target=self.core.agents.answer, args=(data["question"], self.allow)).start()

    def test_every_core_method_has_a_tool_or_a_reason(self):
        methods = self.core.methods().keys()
        self.assertEqual(methods, agent.POLICY.keys() | agent.PRIVATE.keys())
        self.assertFalse(agent.POLICY.keys() & agent.PRIVATE.keys())
        used = set().union(*(func.uses for func in mcp.TOOLS.values())) | {"logs.list"}
        self.assertEqual(used, agent.POLICY.keys())
        for name, func in mcp.TOOLS.items():
            self.assertTrue(func.__doc__, name)
            self.assertLessEqual(set(func.schema["required"]), func.schema["properties"].keys(), name)

    def test_a_person_confirms_however_the_call_is_written(self):
        methods = agent.allowed(self.core)
        outside = str(self.home / "secret.png")
        for method, params in (("data.reset", {}), ("sdk.remove", ["0.2.11"]), ("sdk.remove", {"version": "0.2.11"}),
                               ("session.start", ["usb"]), ("editor.reload", [True]),
                               ("project.add", ["asset", "", "", outside]),
                               ("project.add", dict(kind="asset", source=outside)),
                               ("project.add", dict(kind="asset", source=str(self.root / "../secret.png")))):
            reply = handle(methods, json.dumps(dict(jsonrpc="2.0", id=1, method=method, params=params)))
            self.assertIn("confirm", reply["error"]["message"], method)
        for method in ("project.open", "account.login", "agent.answer", "agent.listen"):
            reply = handle(methods, json.dumps(dict(jsonrpc="2.0", id=1, method=method)))
            self.assertEqual(reply["error"]["code"], -32601)

    def test_window_shares_its_core(self):
        self.allow = True
        self.assertIsNone(mcp.Window.find(self.root, "test"))
        self.core.agents.listen()
        self.assertEqual(json.loads(agent.record(self.root).read_text())["path"], str(self.root))
        if os.name != "nt":
            self.assertEqual(agent.record(self.root).stat().st_mode & 0o777, 0o600)
        session = mcp.Session(self.root)
        self.addCleanup(session.close)
        result = mcp.perform(session, "players", dict(action="add"))
        self.assertEqual(json.loads(result["content"][0]["text"])["players"], [1, 2])
        self.assertEqual(self.core.players, [1, 2])
        self.assertIn(dict(event="changed", method="player.add"), self.events)
        self.assertNotIn("isError", mcp.perform(session, "players", dict(action="reset")))
        self.allow = False
        self.assertIn("refused", mcp.perform(session, "players", dict(action="reset"))["content"][0]["text"])
        self.core.agents.listen(False)
        limit = time.monotonic() + 5
        while session.link.alive() and time.monotonic() < limit:
            time.sleep(.01)
        self.assertIn("allow it again", mcp.perform(session, "project_files", {})["content"][0]["text"])
        self.core.agents.listen(True)
        self.assertNotIn("isError", mcp.perform(session, "project_files", {}))

    def test_a_stranger_does_not_get_in(self):
        self.core.agents.listen()
        record = agent.record(self.root)
        record.write_text(json.dumps(dict(json.loads(record.read_text()), key="0" * 64)))
        self.assertIsNone(mcp.Window.find(self.root, "stranger"))
        self.assertEqual(self.core.agents.clients, [])

    def test_files_stay_in_the_sources(self):
        (self.root / "secret.key").write_text("x")
        (self.root / ".env").write_text("x")
        for path in ("../secret", "/etc/passwd", "secret.key", ".env", ".git/config", "build/x", "a/../b", "missing/x.h",
                     "", "con.h", "C:x", "studio.json", "scenes.scene.json"):
            with self.assertRaises(ValueError, msg=path):
                files.write(self.root, path, "x")
            if not path.endswith(".json"):
                with self.assertRaises(ValueError, msg=path):
                    files.read(self.root, path)
        files.write(self.root, "main.cpp", "int y;\n")
        self.assertEqual(files.read(self.root, "main.cpp")["text"], "int y;\n")
        files.write(self.root, "a.bin", data=base64.b64encode(b"\xff\0").decode())
        self.assertEqual(files.read(self.root, "a.bin")["data"], "/wA=")
        with patch("arclet_studio.projects.validate", side_effect=ValueError("bad manifest")), self.assertRaises(ValueError):
            files.write(self.root, "game.json", "{}")
        self.assertIn("0.2.11", (self.root / "game.json").read_text())
        self.assertEqual(sorted(p.name for p in self.root.iterdir()),
                         [".env", "a.bin", "game.json", "main.cpp", "secret.key"])

    def test_kept_files_have_tools(self):
        self.core.agents.listen(True)
        session = mcp.Session(self.root)
        for path in ("game.json", "studio.json", "assets.json", "scenes/a.scene.json", "prefabs/a.prefab.json"):
            for name, more in (("file_read", {}), ("file_write", dict(text="{}"))):
                answer = mcp.perform(session, name, dict(path=path, **more))
                self.assertTrue(answer["isError"], path)
                self.assertIn("Studio keeps", answer["content"][0]["text"])

    def test_launcher_finds_the_core_in_use(self):
        info = self.core.agents.connect(sys.executable)
        config = json.loads(info["config"])["mcpServers"]["arclet"]
        self.assertEqual(config["args"][-1], str(self.root))
        hello = json.dumps(dict(jsonrpc="2.0", id=1, method="initialize", params=dict(protocolVersion="1999-01-01")))
        env = dict(os.environ, PYTHONPATH=str(Path(__file__).parents[1]))
        # The bundled interpreter is isolated; a checkout under test is not installed in it.
        (self.home / "home/studio/mcp.py").write_text(agent.LAUNCHER.replace('"-IB"', '"-B"'))
        done = subprocess.run([config["command"], *config["args"]], input=hello + "\n", env=env, capture_output=True,
                              encoding="utf-8", timeout=30)
        self.assertEqual(json.loads(done.stdout)["result"]["protocolVersion"], mcp.PROTOCOLS[0], done.stderr)
        self.assertEqual(self.core.agents.connect()["folder"], str(self.root))

    def test_protocol_answers_and_survives_mistakes(self):
        session, sent = mcp.Session(self.root), []
        lines = [b"{", b"[]", b'{"jsonrpc":"2.0","method":"notifications/initialized"}']
        for ident, method, params in ((1, "ping", {}), (2, "tools/list", {}), (3, "resources/list", {}),
                                      (4, "tools/call", dict(name="nothing")),
                                      (5, "tools/call", dict(name="file_read", arguments={})),
                                      (6, "tools/call", dict(name="file_read", arguments=dict(path="main.cpp"))),
                                      (7, "tools/call", dict(name="file_read", arguments=dict(path="main.cpp", more=1)))):
            lines.append(json.dumps(dict(jsonrpc="2.0", id=ident, method=method, params=params)).encode())
        mcp.serve(session, io.BytesIO(b"\n".join(lines)), sent.append)
        found = {r["id"]: r for r in sent if r["id"]}
        self.assertEqual(found[1]["result"], {})
        self.assertEqual(len(found[2]["result"]["tools"]), len(mcp.TOOLS))
        self.assertEqual((found[3]["error"]["code"], found[4]["error"]["code"]), (-32601, -32602))
        self.assertIn("Missing: path", found[5]["result"]["content"][0]["text"])
        self.assertEqual(found[6]["result"]["content"][0]["text"], "int x;\n")
        self.assertTrue(found[7]["result"]["isError"])

    def test_problems_and_console(self):
        root = str(self.root)
        text = (f"{root}/scripts/a.cpp: In function:\n{root}/scripts/a.cpp:7:12: error: 'oops' was not declared\n"
                f"{root}/scripts/a.cpp:9:1: warning: unused\n/usr/include/x.h:3: error: bad\n")
        rows = problems(root, text)
        self.assertEqual([(r["file"], r["line"], r["severity"], r["project"]) for r in rows],
                         [("scripts/a.cpp", 7, "error", True), ("x.h", 3, "error", False),
                          ("scripts/a.cpp", 9, "warning", True)])
        seen = []
        console([b"[game] hi\n", b"\n", b"[sim] exit\n", *[b"[game] x\n"] * 300],
                lambda event, **data: seen.append(data), 2)
        self.assertEqual(seen[0], dict(source="game", text="hi", player=2))
        self.assertEqual(seen[1]["source"], "studio")
        self.assertLess(len(seen), 210)


if __name__ == "__main__":
    unittest.main()
