"""An agent makes a game through MCP alone: art, scene, script, a build error, play, look.

Then the game is opened in an editor's Core: the agent moves there, and its edit is undone from the editor.
"""
import base64
import json
import os
from pathlib import Path
import struct
import subprocess
import sys
import tempfile
import zlib

import arclet_sdk as sdk
from arclet_studio import projects

CORE = [sys.executable, "-X", "utf8", "-m", "arclet_studio"]
CODE = """#include "scene_data.h"

namespace {
using namespace arc::scene;

void create(World &w, Actor &a) { arc::sys().core->log("hero at start"); }

void update(World &w, Actor &a) {
  if (arc::held(ARC_BTN_RIGHT)) a.x += a.integer("speed");
  if (arc::pointer().down) a.x = arc::pointer().x;
}
}  // namespace

const Behaviour game_scripts::NAME = {create, update};
"""


class Agent:
    def __init__(self, root):
        self.proc = subprocess.Popen([*CORE, "mcp", str(root)], stdin=subprocess.PIPE, stdout=subprocess.PIPE)
        self.number = 0
        hello = self.request("initialize", protocolVersion="2025-06-18", capabilities={},
                             clientInfo=dict(name="smoke", version="1"))
        assert hello["protocolVersion"] == "2025-06-18" and "tools" in hello["capabilities"], hello
        self.send(dict(jsonrpc="2.0", method="notifications/initialized"))

    def send(self, message):
        self.proc.stdin.write(json.dumps(message).encode() + b"\n")
        self.proc.stdin.flush()

    def request(self, method, **params):
        self.number += 1
        self.send(dict(jsonrpc="2.0", id=self.number, method=method, params=params))
        reply = json.loads(self.proc.stdout.readline())
        assert reply["id"] == self.number, reply
        return reply["result"]

    def tool(self, tool, /, fails=False, **arguments):
        result = self.request("tools/call", name=tool, arguments=arguments)
        texts = [c["text"] for c in result["content"] if c["type"] == "text"]
        assert bool(result.get("isError")) == fails, (tool, texts)
        self.pictures = [base64.b64decode(c["data"]) for c in result["content"] if c["type"] == "image"]
        text = "\n".join(texts)
        try:
            return json.loads(text)
        except ValueError:
            return text

    def close(self):
        self.proc.stdin.close()
        assert self.proc.wait(20) == 0


def png(width, height, colour):
    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
    rows = (b"\0" + bytes(colour) * width) * height
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0)) \
        + chunk(b"IDAT", zlib.compress(rows)) + chunk(b"IEND", b"")


def left(picture, colour=(255, 0, 77)):
    """The first column with the hero's colour in a picture this server made."""
    width, height = struct.unpack(">II", picture[16:24])
    size = struct.unpack(">I", picture[33:37])[0]
    data = zlib.decompress(picture[41:41 + size])
    found = [x for y in range(height) for x in range(width)
             if all(abs(a - b) < 12 for a, b in zip(data[y * (width * 3 + 1) + 1 + x * 3:][:3], colour))]
    return min(found, default=None)


def play(agent, display):
    agent.tool("run", display=display)
    before = agent.pictures[0]
    agent.tool("press", steps=[dict(buttons=["RIGHT"], ms=400)])
    after = agent.pictures[0]
    assert before != after, "the hero did not move on " + display
    assert "hero at" in agent.tool("console")
    return before, after


def scene_sdk():
    """The newest SDK with scenes: from ARCLET_SDK_SOURCE, installed, or published."""
    if source := os.environ.get("ARCLET_SDK_SOURCE"):
        pin = json.loads((Path(source) / "sdk.json").read_bytes())["version"]
        if not (sdk.home() / "sdks" / pin).exists():
            sdk.install(pin, source=Path(source))
        return pin
    ready = [r["version"] for r in projects.catalog() if r["compatible"] and
             (r["installed"] or r["published"])]
    pin = ready[0]
    if not next(r for r in projects.catalog() if r["version"] == pin)["installed"]:
        sdk.install_published(pin)
    return pin


def main():
    pin = scene_sdk()
    keep = Path(sys.argv[1]) if len(sys.argv) > 1 else None
    with tempfile.TemporaryDirectory() as work:
        root = projects.create(str(Path(work).resolve() / "agent-game"), "Agent game", pin, "2d")
        agent = Agent(root)
        names = [t["name"] for t in agent.request("tools/list")["tools"]]
        assert "scene_edit" in names and agent.request("ping") == {}
        info = agent.tool("project_info")
        assert info["window"] is False and info.get("check", {}).get("sdk") == pin, info
        assert "Script component" in agent.tool("sdk_docs", guide="scenes")

        agent.tool("folder_add", name="art")
        agent.tool("file_write", path="art/box.png", data=base64.b64encode(png(8, 8, (255, 0, 77))).decode())
        agent.tool("asset_add", path="art/box.png")
        assert agent.pictures, "no picture of the sprite"
        art = next(i for i, name in agent.tool("scene_read")["assets"].items() if name == "box")

        script = agent.tool("script_add", name="walker", fields=dict(speed="int"))
        code = CODE.replace("NAME", script["type"])
        agent.tool("file_write", path=script["path"], text=code.replace("a.x += ", "a.x += oops + "))
        start = agent.tool("scene_read")["start"]
        made = agent.tool("scene_edit", changes=[dict(op="add", id=start, value=dict(name="Box", components=[
            dict(type="Position2D", x=20, y=30), dict(type="Sprite", asset=art),
            dict(type="Script", source=script["path"], values=dict(speed=1))]))])
        assert made["unsaved"]
        assert "speed" in agent.tool("scene_edit", fails=True, changes=[
            dict(op="field", id=made["added"][0]["components"][2], field="speed", value="fast")])

        problem = agent.tool("run", fails=True)
        line = 1 + next(i for i, t in enumerate(code.splitlines()) if "a.x +=" in t)
        assert f"scripts/walker.cpp:{line}:" in problem and "oops" in problem, problem
        agent.tool("file_write", path=script["path"], text=code)
        before, after = play(agent, "color")
        assert left(before) < left(after), (left(before), left(after))
        agent.tool("press", steps=[dict(touch=[40, 100]), dict(touch=[240, 100], ms=300)])
        assert left(agent.pictures[0]) > left(after), "the hero did not go to the finger"
        play(agent, "mono")
        agent.tool("press", fails=True, steps=[dict(touch=[40, 40])])

        # Pause, look inside, change a value there and carry it into the scene.
        assert agent.tool("play", action="pause") is None or agent.pictures
        state = agent.tool("play", action="state")
        box = next(o for o in state["objects"] if o["id"] == made["added"][0]["id"])
        assert state["paused"] and box["values"] == dict(speed=1), box
        agent.tool("play", action="change", slot=box["slot"], field="speed", value=3)
        agent.tool("play", action="change", slot=box["slot"], field="x", value=40)
        agent.tool("play", action="step")
        moved = next(o for o in agent.tool("play", action="state")["objects"] if o["id"] == box["id"])
        assert (moved["x"], moved["values"]) == (40, dict(speed=3)), moved
        assert "speed\": 1" in json.dumps(agent.tool("scene_read", id=start)).replace("\\", "")
        agent.tool("play", action="resume")
        assert [c["field"] for c in agent.tool("play", action="changes")] == ["speed", "x"]
        agent.tool("play", action="keep", numbers=[0])
        assert "speed\": 3" in json.dumps(agent.tool("scene_read", id=start)).replace("\\", "")
        agent.tool("scene_history", action="undo")
        agent.tool("scene_save")
        assert "int32_t" in agent.tool("script_hints", find="integer") and "World::move" in agent.tool("script_hints")
        assert "Tiles" in agent.tool("scene_components")["components"]
        if keep:
            (keep / "mcp-before.png").write_bytes(before)
            (keep / "mcp-after.png").write_bytes(after)
        agent.tool("stop")
        assert "No game" in agent.tool("screenshot", fails=True)

        for name, arguments in (("players", dict(action="reset")), ("sdk_versions", dict(action="remove", version=pin)),
                                ("scene_history", dict(action="discard")), ("asset_remove", dict(name="box"))):
            assert "confirm" in agent.tool(name, fails=True, **arguments), name
        agent.tool("file_write", fails=True, path="studio.json", text="{}")

        # The person opens the game: the agent moves to the Core of that window.
        window = Editor(root)
        agent.tool("scene_edit", changes=[dict(op="set", id=made["ids"][0], field="name", value="Crate")])
        info = agent.tool("project_info")
        assert info["window"] is True and "check" in info, info
        assert window.events("agent")[-1]["agents"] == ["smoke"]
        assert any(e["method"] == "editor.apply" for e in window.events("changed"))
        window.call("editor.undo")
        assert "Crate" not in json.dumps(agent.tool("scene_read", id=start))
        window.answer = False
        assert "refused" in agent.tool("asset_remove", fails=True, name="box")
        window.answer = True
        agent.tool("asset_remove", fails=True, name="box")  # still drawn in the scene
        agent.tool("players", action="reset")
        play(agent, "color")
        assert window.events("running") and window.call("core.state")["session"]
        assert any(e["text"].startswith("hero at") for e in window.events("log"))
        agent.tool("stop")
        window.call("agent.listen", enabled=False)
        assert "disconnected" in agent.tool("project_info", fails=True)
        window.call("agent.listen", enabled=True)
        agent.tool("project_info")
        window.close()
        assert agent.tool("project_info")["window"] is False
        agent.close()
    print("mcp smoke passed")


class Editor:
    """A window's side of the protocol: it listens for agents and answers their questions."""

    def __init__(self, root):
        import queue
        import threading
        self.proc = subprocess.Popen([*CORE, "serve", "--stdio"], stdin=subprocess.PIPE, stdout=subprocess.PIPE)
        self.seen, self.replies, self.answer, self.number = [], queue.Queue(), True, 0
        self.lock = threading.Lock()

        def read():
            for line in self.proc.stdout:
                data = json.loads(line)
                if "method" not in data:
                    if data["id"] is not None:
                        self.replies.put(data)
                    continue
                event = data["params"]
                self.seen.append(event)
                if event["event"] == "confirm" and "method" in event:
                    self.send("agent.answer", dict(question=event["question"], allow=self.answer), None)
        self.reader = threading.Thread(target=read)
        self.reader.start()
        self.call("project.open", path=str(root))
        self.call("agent.listen")

    def send(self, method, params, ident):
        with self.lock:
            self.proc.stdin.write(json.dumps(dict(jsonrpc="2.0", id=ident, method=method, params=params)).encode() + b"\n")
            self.proc.stdin.flush()

    def call(self, method, **params):
        self.number += 1
        self.send(method, params, self.number)
        reply = self.replies.get(timeout=30)
        assert "result" in reply, reply
        return reply["result"]

    def events(self, kind):
        return [e for e in list(self.seen) if e["event"] == kind]

    def close(self):
        self.proc.stdin.close()
        assert self.proc.wait(20) == 0
        self.reader.join()


if __name__ == "__main__":
    main()
