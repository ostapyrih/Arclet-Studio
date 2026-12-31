"""The MCP server of Arclet Studio: one game project for an agent such as Claude Code or Codex.

It has no logic of its own. A tool calls the same Core methods as the window, in the Core of
the window when the game is open there, otherwise in a Core of its own.
"""
import argparse
import base64
from collections import deque
import inspect
import json
from pathlib import Path
import queue
import socket
import sys
import threading
import time
from uuid import uuid4

from . import agent, platform_io
from . import files, scenes, settings, space
from .core import Core
from .picture import frame, png
from .rpc import handle

PROTOCOLS = ("2025-06-18", "2025-03-26", "2024-11-05")
BUTTONS = ("UP", "DOWN", "LEFT", "RIGHT", "A", "B", "X", "Y", "L1", "R1", "L2", "R2", "START", "SELECT", "L3", "R3")
END = ("finished", "failed", "cancelled")
INSTRUCTIONS = """Arclet is a handheld game console; this server edits and runs one game project for it.
Start with project_info: it also tells what is wrong with the scenes. Games are C++ with the Arclet SDK: read sdk_docs before writing code ("scenes" for games
with scenes, "2d" and "api" otherwise). A game with scenes has objects with components in scenes, and scripts for
behaviour; scene_components lists every component. Usual loop: scene_edit, script_add and file_write, then run, press
buttons, look at the picture, read the console; play pauses the game and shows the values of its objects. Scene edits
are a draft with history until scene_save; run saves them. Never write game.json, studio.json,
assets.json, *.scene.json or *.prefab.json yourself, also not with your own file tools: Studio keeps them. Use
game_settings for displays, buttons, features, players, memory and achievements, store_page for the name, version and
texts, sdk_versions for the SDK, scene_edit, script_add and the asset tools for the rest. store_page and server_release take a finished game to the
Store; a reviewer approves and publishes it on the website. When the person has the game open in
Arclet Studio, you share that window's draft and they see each change and can undo it. Deleting, resetting data,
importing files from outside the project, every action on the server and starting a real console wait for the person's confirmation there."""


class Failure(Exception):
    """What went wrong, in words the agent can act on."""


def only_port(rows):
    """The console on a cable: one Studio has met, else the only board there is."""
    found = [r for r in rows if r["name"]] or rows
    if len(found) != 1:
        raise Failure("Connect one console by USB. Found: " +
                      (", ".join(f"{r['port']} {r['name'] or 'not checked yet'}" for r in found) or "none"))
    return found[0]["port"]


class Link:
    """Core's methods and events, wherever Core runs."""

    def __init__(self):
        self.events = deque(maxlen=2000)
        self.news = threading.Condition()

    def event(self, data):
        with self.news:
            self.events.append(data)
            self.news.notify_all()

    def wait(self, found, timeout):
        """The first event `found` accepts, also one that has already come."""
        limit = time.monotonic() + timeout
        with self.news:
            while True:
                for data in list(self.events):
                    if found(data):
                        return data
                left = limit - time.monotonic()
                if left <= 0 or not self.alive():
                    return None
                self.news.wait(min(left, 1))


class Own(Link):
    """A Core without a window."""
    window = False

    def __init__(self, root):
        super().__init__()
        self.core = Core(self.event)
        try:
            self.core.open(str(root))
        except BaseException:
            self.core.close()
            raise
        self.methods = agent.allowed(self.core)

    def alive(self):
        return True

    def ask(self, request):
        return handle(self.methods, json.dumps(request))

    def close(self):
        self.core.close()


class Window(Link):
    """The Core of an open editor window."""
    window = True

    def __init__(self, sock, stream):
        super().__init__()
        self.sock, self.stream = sock, stream
        self.replies = queue.Queue()
        self.open = True
        threading.Thread(target=self.read, daemon=True).start()

    @classmethod
    def find(cls, root, name):
        """The open window of this project, None without one."""
        try:
            data = json.loads(agent.record(root).read_text(encoding="utf-8"))
            sock = socket.create_connection(("127.0.0.1", data["port"]), 2)
        except (OSError, ValueError, KeyError):
            return None  # no window, or one that crashed and left its record
        try:
            sock.sendall(json.dumps(dict(key=data["key"], name=name)).encode() + b"\n")
            stream = sock.makefile("rb")
            entered = json.loads(stream.readline(4096))["entered"]
        except (OSError, ValueError, KeyError):
            sock.close()
            return None
        if not entered:
            sock.close()
            raise Failure("The person disconnected agents from this project in Arclet Studio. Ask them to allow it again")
        sock.settimeout(None)
        return cls(sock, stream)

    def read(self):
        try:
            for line in self.stream:
                data = json.loads(line)
                if data.get("method") == "studio.event":
                    self.event(data["params"])
                else:
                    self.replies.put(data)
        except (OSError, ValueError):
            pass
        self.open = False
        self.replies.put(None)
        with self.news:
            self.news.notify_all()

    def alive(self):
        return self.open

    def ask(self, request):
        try:
            self.sock.sendall(json.dumps(request).encode() + b"\n")
            reply = self.replies.get(timeout=agent.ANSWER + 60)
        except (OSError, queue.Empty):
            reply = None
        if reply is None:
            self.close()
            raise Failure("The Arclet Studio window closed or disconnected this agent. Look at the state again before going on")
        return reply

    def close(self):
        self.open = False
        try:
            self.sock.shutdown(socket.SHUT_RDWR)
        except OSError:
            pass
        self.sock.close()


TOOLS = {}


def tool(uses, required=(), **properties):
    """Register a tool. `uses` names every Core method it may call."""
    def add(func):
        func.uses = frozenset(uses.split())
        assert func.uses <= agent.POLICY.keys(), func.uses - agent.POLICY.keys()
        func.schema = dict(type="object", properties=properties, required=list(required), additionalProperties=False)
        assert func.__name__ not in TOOLS, func.__name__
        TOOLS[func.__name__] = func
        return func
    return add


def text(about, **more):
    return dict(type="string", description=about, **more)


def number(about, **more):
    return dict(type="integer", description=about, **more)


def choice(about, *values):
    return dict(type="string", description=about, enum=list(values))


def flag(about):
    return dict(type="boolean", description=about)


def image(data):
    return dict(type="image", data=base64.b64encode(data).decode("ascii"), mimeType="image/png")


class Session:
    """What one agent works with: the project, the Core it is in and the running game."""

    def __init__(self, root):
        self.root = Path(root).resolve()
        self.name = "MCP"
        self.link = None
        self.uses = frozenset()
        self.running = None
        self.number = 0

    def close(self):
        if self.link:
            self.link.close()
            self.link = None

    def connect(self):
        """Stay in the Core in use; move to a window as soon as the person opens one."""
        if self.link and (self.link.window and self.link.alive()):
            return
        window = Window.find(self.root, self.name)
        if window or self.link is None or self.link.window:
            self.close()
            self.running = None
            self.link = window or Own(self.root)

    def call(self, method, **params):
        assert method in self.uses, method
        self.number += 1
        reply = self.link.ask(dict(jsonrpc="2.0", id=self.number, method=method, params=params))
        if "error" in reply:
            message = reply["error"]["message"]
            if reply["error"]["code"] == -32001:
                message += ". Call stop, or wait for the running game or build to end"
            raise Failure(message)
        return reply["result"]

    # What several tools share

    def scenes(self):
        """The open draft, with edits of a window or an agent that closed without saving."""
        if not (self.root / "studio.json").is_file():
            raise Failure("This game is made of its own code (game_main) and has no scenes. Work in its C++ files")
        state = self.call("editor.open")
        if state["recovery"]:
            state = self.call("editor.recover")
        return state

    def save(self):
        if not (self.root / "studio.json").is_file():
            return
        try:
            state = self.scenes()
        except Failure:
            if scenes.use(self.root)[1]:
                return  # no draft can be open; the build says what is wrong in the files
            raise
        if state["dirty"]:
            result = self.call("editor.save")
            if not result["saved"]:
                raise Failure("Files changed on disk under unsaved scene edits: " + "\n".join(result["conflicts"].values()))

    def operation(self, method, timeout=600, **params):
        """Start an operation; its first event that says how it went."""
        return self.follow(self.call(method, **params)["operation"], timeout)

    def follow(self, number, timeout, until=("running", *END)):
        event = self.link.wait(lambda e: e.get("operation") == number and e["event"] in until, timeout)
        if event is None:
            raise Failure("No answer in time" if self.link.alive() else "The Arclet Studio window closed")
        if event["event"] == "failed":
            raise Failure(problems(event))
        return event

    def ended(self):
        """How the running game ended, None while it runs. A game the person started counts."""
        self.running = self.running or self.call("core.state")["session"]
        if self.running is None:
            raise Failure("No game is running. Call run first")
        number = self.running["operation"]
        with self.link.news:
            return next((e for e in self.link.events if e.get("operation") == number and e["event"] in END), None)

    def look(self, player=None):
        event = self.ended()
        if event:
            self.running = None
            raise Failure(f"The game ended: {event.get('reason') or 'exit code ' + str(event.get('exitCode', 0))}\n"
                          + self.lines(number=event["operation"]))
        clients = {c["player"]: dict(self.running, **c) for c in self.running.get("clients", [])} or \
            {self.running.get("player"): self.running}
        clients = {number: client for number, client in clients.items() if "media" in client}
        if not clients:
            raise Failure("A console on USB gives no picture. Read the console")
        if player is not None and player not in clients:
            raise Failure("Players in this game: " + ", ".join(map(str, clients)))
        client = clients[player] if player is not None else next(iter(clients.values()))
        path, width, height = client["media"], client["width"], client["height"]
        try:
            pixels = frame(path, width, height)
        except OSError:
            raise Failure("The game has just ended. Read the console") from None
        return image(png(width, height, pixels, 4 if width < 200 else 2))

    def lines(self, number=None, count=40):
        rows = [e for e in self.call("logs.list") if e["event"] == "log" and number in (None, e["operation"])]
        return "\n".join((f"[player {e['player']}] " if len({r["player"] for r in rows}) > 1 else "")
                         + ("" if e["source"] == "game" else "[studio] ") + e["text"] for e in rows[-count:])


def problems(event):
    rows = [f"{p['file']}:{p['line']}:{p['column']}: {p['severity']}: {p['message']}" for p in event.get("problems", [])]
    return "\n".join([event.get("reason") or "Failed", *(rows or event.get("output") or [])])


# The project

def kept(path):
    """Files that Studio keeps have tools instead."""
    if files.owned(path):
        name = path.rpartition("/")[2]
        raise Failure(f"Studio keeps {name}. Use " + {
            "game.json": "game_settings, store_page for the name, version and texts, or sdk_versions",
            "assets.json": "asset_read and asset_add"}.get(name, "scene_read and scene_edit"))


@tool("settings.read settings.write editor.open editor.recover editor.save", values=dict(
    type="object", additionalProperties=False, description="What to change; without it, only read", properties=dict(
        display=dict(type="array", items=dict(type="string", enum=["mono", "color"])),
        features=dict(type="object", description="Name to no, uses (works without it) or requires: " + ", ".join(settings.FEATURES)),
        buttons=dict(type="object", description="Besides the arrows, A and B; name to no, uses or requires: " + ", ".join(settings.BUTTONS)),
        hosts=dict(type="array", items=dict(type="string"), description="Sites the game asks with the net feature"),
        ram=dict(type="integer", description="Least memory in bytes, 0 for the usual"),
        ram_wanted=dict(type="integer", description="Memory in bytes the game would like"),
        sessions=dict(type=["object", "null"], description="Online rooms: {max_players, player_create, relay, wasm}"),
        server=dict(type=["string", "null"], description="Server code, a .cpp in server/"),
        achievements=dict(type="array", items=dict(type="object"), description="[{id, title, goal}]"))))
def game_settings(s, values=None):
    """What the game needs from a console and the server: displays, buttons, features, online players, memory, achievements. Services and versions on the server belong to server_release and the Developer Console."""
    if values is None:
        return s.call("settings.read")
    s.save()
    return s.call("settings.write", values=values)


@tool("core.info core.state tools.check project.validate project.files sdk.catalog")
def project_info(s):
    """The game: its name, version, SDK, whether scenes or its own code run it, what is wrong with its settings or the scenes, and whether the person has it open in Arclet Studio."""
    info, tools = s.call("core.info"), s.call("tools.check")
    result = dict(folder=str(s.root), window=s.link.window, core=info["version"], compiler=tools["compiler"],
                  state=s.call("core.state"), game=(meta := scenes.sdk.metadata(s.root)).get("id"),
                  name=meta.get("name"), version=meta.get("version"), sdk=meta.get("sdk"))
    try:
        result["check"] = s.call("project.validate")
    except Failure as error:
        result["problem"] = str(error)
    way, problem = scenes.use(s.root)
    result["made"] = dict(scenes="Scenes run this game: the SDK makes game_main from them, behaviour is in scripts",
                          code="Own code: this game has its own game_main in C++, which is as current as scenes. "
                               "It has no scenes: work in its C++ files")[way]
    if problem:
        result["sceneProblem"] = problem + ". Studio cannot open the scenes. Tell the person: git_change restore brings back the last good file"
    result["files"] = sum(e["kind"] != "folder" for e in s.call("project.files")["entries"])
    pin = result["sdk"]
    result["sdkInstalled"] = any(r["installed"] for r in s.call("sdk.catalog") if r["version"] == pin)
    return result


@tool("project.files")
def project_files(s):
    """Folders and source files of the game with their kinds and the IDs of scenes and prefabs."""
    return s.call("project.files")


@tool("file.read", ["path"], path=text("Path in the project, for example scripts/player.cpp"))
def file_read(s, path):
    """Read one file of the game. Pictures come as an image. What Studio keeps is read with scene_read, game_settings and asset_read."""
    kept(path)
    result = s.call("file.read", path=path)
    if "text" in result:
        return result["text"]
    if path.lower().endswith(".png"):
        return [dict(type="image", data=result["data"], mimeType="image/png")]
    return result


@tool("file.write", ["path"], path=text("Path in an existing folder of the project"),
      text=text("The whole new text of the file"), data=text("Base64 of a binary file such as a PNG or WAV, instead of text"))
def file_write(s, path, text=None, data=None):
    """Create or replace one source file: code, a picture or sound. Settings of the game, scenes and assets have tools of their own."""
    kept(path)
    return s.call("file.write", path=path, text=text, data=data)


@tool("file.move editor.open editor.recover editor.save", ["path", "to"], path=text("File or folder in the project"),
      to=text("Its new path, in an existing folder"))
def file_move(s, path, to):
    """Rename or move a file or folder. Scenes, assets and registered scripts follow it; #include lines do not."""
    s.save()
    return s.call("file.move", path=path, to=to)


@tool("project.search", ["text"], text=text("Part of a line, 2 to 200 characters"))
def file_search(s, text):
    """Find lines in the project's sources, scenes and other text files. Returns path, line and text."""
    return s.call("project.search", text=text)


@tool("file.restore editor.open editor.recover editor.save", ["trash"], trash=text("The trash value file_delete returned"))
def file_restore(s, trash):
    """Put a deleted file or folder back."""
    s.save()
    return s.call("file.restore", trash=trash)


@tool("file.duplicate editor.open editor.recover editor.save", ["path"], path=text("File in the project"))
def file_duplicate(s, path):
    """Copy a file next to itself under the next free name. A scene, prefab, script or asset gets its own ID, so both work at once."""
    s.save()
    return s.call("file.duplicate", path=path)


@tool("file.remove editor.open editor.recover editor.save", ["paths"],
      paths=dict(type="array", minItems=1, items=dict(type="string"), description="Files and folders in the project, deleted together"))
def file_delete(s, paths):
    """Delete files and folders; the person confirms. An asset leaves the game with its file; instances of a deleted prefab become ordinary objects. What the game still uses is refused with the place that uses it."""
    s.save()
    return s.call("file.remove", path=paths)


@tool("project.add editor.open editor.recover editor.save", ["name"], name=text("Latin letters, digits, _ and -"),
      folder=text("Parent folder, empty for the project root"))
def folder_add(s, name, folder=""):
    """Create a folder in the project."""
    return s.call("project.add", kind="folder", folder=folder, name=name)


@tool("project.build project.bundle session.stop", target=choice(
    "console: a local .arc for a real console, needs the Xtensa toolchain. bundle: the .arcb source package", "console", "bundle"))
def build(s, target="console"):
    """Build a package from the saved game. Compiler errors come back by file and line. To check code quickly, use run instead."""
    if target == "bundle":
        return s.call("project.bundle")
    result = s.operation("project.build")
    return dict(package=result["package"], compatibility=result["compatibility"])


# Scenes

@tool("editor.open editor.recover scene.layout scene.initialize", id=text("Scene or prefab ID; without it, the list of them"))
def scene_read(s, id=None):
    """Without id: scenes, prefabs, assets for sprites, registered scripts with their fields, the start scene and unsaved files. With id: its objects, components and where each object is: on the screen, or in the world for an object in 3D."""
    files = (state := s.scenes())["files"]
    studio = files["studio.json"]
    docs = {d["id"]: d for name, d in files.items() if name.endswith((".scene.json", ".prefab.json"))}
    if id is not None:
        if id not in docs:
            raise Failure("Scenes and prefabs: " + ", ".join(docs))
        places = {o["id"]: dict(visible=o["visible"], **(dict(zip(space.AXES, o["place"])) if o["place"] else dict(x=o["x"], y=o["y"])))
                  for o in s.call("scene.layout", id=id)["objects"]}
        return dict(id=id, name=docs[id]["name"], objects=[dict(o, screen=places[o["id"]]) for o in docs[id]["objects"]])
    return dict(start=studio["start"], unsaved=state["dirty"], undo=state["undo"], redo=state["redo"],
                scenes=[dict(id=d["id"], name=d["name"], objects=len(d["objects"]))
                        for n, d in files.items() if n.endswith(".scene.json")],
                prefabs=[dict(id=d["id"], name=d["name"]) for n, d in files.items() if n.endswith(".prefab.json")],
                assets=studio["assets"], scripts=studio.get("runtime", {}).get("scripts", {}),
                values=studio.get("runtime", {}).get("values", {}),
                **({"problem": wrong + ". Studio cannot show the scenes until this is repaired"}
                   if (wrong := scenes.use(s.root)[1]) else {}),
                **({"problems": found} if (found := state.get("problems")) else {}))


CHANGE = dict(type="object", required=["op", "id"], properties=dict(
    op=choice("What to do", "add", "set", "field", "remove", "move", "duplicate", "copy", "create", "start",
              "paint", "prefab", "unpack", "override", "reset", "promote", "value"),
    id=text("The scene, object or component it is about"),
    value=dict(description="add: the new object or component. set, field: the new value. value: {start, save}, or null to remove the number"),
    renamed=text("value: the new name; everything that uses the number follows"),
    ids=dict(type="array", items=dict(type="string"), description="copy, duplicate: more objects of the same scene, copied together"),
    field=text("set: a property such as name, x, y, asset, visible, prefab. field, override: a value; reset, promote: only this one"),
    component=text("override, reset, promote: the component of the prefab"),
    cells=dict(type="array", items=dict(type="array", items=dict(type="integer"), minItems=3, maxItems=3),
               description="paint: [column, row, tile] each, tile -1 to erase"),
    prefab=text("prefab: the ID of the new prefab"),
    parent=text("move: the new parent object, absent for the top level"),
    before=text("move: the object to stand before"), after=text("move: the object to stand after"),
    scene=text("copy: the scene to copy into"), name=text("create: the name of the new scene")))


def named(value):
    """New objects and components get their IDs here, so that the reply can tell them."""
    if isinstance(value, dict):
        value = dict(value)
        value.setdefault("id", "id_" + uuid4().hex[:12])
        if "type" not in value and "schema" not in value:
            value["components"] = [named(c) for c in value.get("components", [])]
    return value


@tool("scene.components")
def scene_components(s):
    """Every component type with its fields: kind, allowed values and the value of a new one ("new"; null means you choose). Also the fields of an animation clip and the types of script fields."""
    return {k: v for k, v in s.call("scene.components").items() if k != "font"}


@tool("editor.open editor.recover editor.apply", ["changes"], changes=dict(type="array", minItems=1, items=CHANGE,
      description="Changes applied together and undone together"))
def scene_edit(s, changes):
    """Change scenes. Objects are drawn in list order, x and y are relative to the parent object.
Add an object to a scene: {"op":"add","id":"level1","value":{"name":"Hero","components":[{"type":"Position2D","x":40,"y":100},{"type":"Sprite","asset":"hero_art"},{"type":"Script","source":"scripts/hero.cpp","values":{"speed":2}}]}}.
Add a component: the same with an object's id. An object has at most one of Sprite, Tiles, Animation and Shape, and up to 8 different scripts. Fields you leave out get their usual values; scene_components lists all types: Position2D, Sprite, Animation, Tiles, Shape, Layer (draw order, parallax, repetition), Particles, Background, Fade, Box (solid, floors one can jump through, a tag and which tag it notices), Body (speed, gravity, walls), Path (moving platforms), Event, Script, Camera, Screen, Text, Button. "enabled":false switches a component off until an Event or a script turns it on.
Event is the ready-made logic: when something happens, it does a list of actions. A coin: {"type":"Event","when":"touch","tag":"hero","do":[{"do":"add","value":"coins"},{"do":"play","asset":"coin_sound"},{"do":"remove"}]}. when: start, touch and leave (tag: whom), press (of its Button), remove, button (button), every and after (time in ms), number (value, test, amount: once it becomes true), outside (left the view), wall. With value set on another "when", it works only while that is true. Actions act on this object, or on "who":"other" (the one it touches) or "who":"object" with "object". call runs the event hook of its scripts with a name. scene_components lists the actions with their fields.
To open another scene, give a Button a target, or call world.go("level2", "door") in a script: the second name is the object to arrive at, and the hero's create hook calls world.arrive(actor). A script field of type spot lets the author choose such an object.
Cameras: a scene may have several, Camera (flat) and Camera3D; the active one decides what is seen, the flat world or the 3D one, and Screen objects are seen with both. The one with "first":true starts, else the first in the list. An Event with the action camera, or world.look(actor), changes it.
3D: an object with a Position3D (x right, y up, z forward, in whole units; yaw, pitch and roll in degrees), and everything under it, is in 3D. It takes Model (an OBJ asset), Box3D (its size for touching and walls), Spin, Camera3D (a scene with 3D needs one; it can follow an object) and Script, not the flat components such as Sprite, Box or Text. Light3D is on any object, once. Flat objects of the same scene are drawn over the world, or behind it with a Layer order below 0. A game not made in 3D first needs scene_enable with space. Read sdk_docs "3d" and "scenes" first.
Paint a level: {"op":"paint","id":TILES_COMPONENT,"cells":[[column,row,tile],...]}; the layer grows as needed.
Numbers of the whole game, such as coins and lives: {"op":"value","id":"coins","value":{"start":0,"save":false}}. An Event changes them and waits for them, a Text shows one as {coins}, a script uses world.value("coins").
Prefabs: {"op":"prefab","id":OBJECT,"prefab":"enemy","name":"Enemy"} turns an object with its children into a prefab and an instance of it; more instances are objects with "prefab":"enemy". Change one instance: {"op":"override","id":INSTANCE,"component":COMPONENT_OF_PREFAB,"field":"speed","value":3}; reset drops such changes, promote moves them into the prefab. {"op":"unpack","id":INSTANCE} makes it an ordinary object again.
Change a property: {"op":"set","id":COMPONENT,"field":"x","value":10}; a script value: {"op":"field","id":COMPONENT,"field":"speed","value":3}. Remove: {"op":"remove","id":...}. New scene: {"op":"create","id":"level2","name":"Level 2"}; first scene of the game: {"op":"start","id":"level2"}.
IDs of new objects and components may be left out; the reply has them."""
    s.scenes()
    ops = [dict(c, value=named(c["value"])) if c.get("op") == "add" and "value" in c else c for c in changes]
    result = s.call("editor.apply", changes=ops)
    if not result["applied"]:
        found = result["diagnostic"]
        raise Failure(" ".join(str(found[k]) for k in ("file", "field", "reason") if found.get(k)))
    made = [dict(id=c["value"]["id"], components=[x["id"] for x in c["value"].get("components", [])])
            for c in ops if c.get("op") == "add"]
    return dict(ids=result["ids"], added=made, unsaved=result["dirty"])


@tool("editor.open editor.recover editor.undo editor.redo editor.compare editor.reload", ["action"], action=choice(
    "undo or redo one step, an edit of the scenes or files that were moved, deleted or copied; compare the draft with files changed on disk; discard all unsaved edits (the person confirms)",
    "undo", "redo", "compare", "discard"))
def scene_history(s, action):
    """Step through the shared history of scene edits, or drop the draft."""
    if action == "discard":
        state = s.call("editor.reload", discard=True)
    elif action == "compare":
        s.scenes()
        return s.call("editor.compare")
    else:
        s.scenes()
        state = s.call("editor." + action)
    return dict(undo=state["undo"], redo=state["redo"], unsaved=state["dirty"])


@tool("editor.open editor.recover editor.save")
def scene_save(s):
    """Write the scene draft to the game's files."""
    s.save()
    return dict(saved=True)


@tool("editor.open editor.recover editor.references", ["id"], id=text("The scene, prefab, asset or object"))
def scene_find(s, id):
    """Where something is used."""
    s.scenes()
    return s.call("editor.references", id=id)


@tool("scene.initialize scene.space", space=flag("Allow 3D in a game that already has scenes: turns the 3d feature on and leaves only color displays"))
def scene_enable(s, space=False):
    """Make a game of scenes: an empty scene and folders. Refused while the game has its own game_main: a game is made of scenes or of its own code, never both."""
    if space:
        return s.call("scene.space")
    preview = s.call("scene.initialize")
    made = s.call("scene.initialize", confirm=preview["confirm"])
    return dict(created=[*made["directories"], *made["create"]])


@tool("project.add editor.open editor.recover editor.save editor.apply file.write project.files", ["name"],
      name=text("File name without .cpp, for example player"),
      fields=dict(type="object", description="Values set per object in scenes: name to type. New links start empty",
                  additionalProperties=choice("", "int", "bool", "object", "sprite", "sound", "music", "scene")),
      object=text("Put the new script on this object of a scene"),
      code=text("The whole source, defining const arc::scene::Behaviour game_scripts::Name. Without it an empty script is made"))
def script_add(s, name, fields=None, code=None, object=None):
    """Create scripts/NAME.cpp and register it, so that objects can use it as a Script component. The reply names the C++ type to define. For an existing script it changes the fields and code; objects keep the values that still fit."""
    path = f"scripts/{name}.cpp"
    s.save()
    if not any(e["path"] == path for e in s.call("project.files")["entries"]):
        s.call("project.add", kind="script", folder="scripts", name=name, **({} if object is None else dict(object=object)))
    elif object is not None:
        raise Failure("The script exists. Add a Script component with scene_edit")
    script = s.scenes()["files"]["studio.json"]["runtime"]["scripts"].get(path)
    if script is None:
        raise Failure(f"{path} exists but is not registered as a script of the game")
    if fields is not None and fields != script["fields"]:
        result = s.call("editor.apply", changes=[dict(op="fields", id=script["type"], source=path, fields=fields)])
        if not result["applied"]:
            raise Failure(result["diagnostic"]["reason"])
        s.save()
        script = dict(script, fields=fields)
    if code is not None:
        s.call("file.write", path=path, text=code)
    return dict(path=path, **script)


@tool("script.hints", find=text("Part of a name, for example move or ARC_BTN"),
      type=text("Only members of this type, for example World or Actor"))
def script_hints(s, find="", type=None):
    """Functions, types and constants a script can use from this game's SDK, with their arguments, and the game's own names. Without arguments: what World and Actor offer."""
    found = s.call("script.hints")
    if not find and type is None:
        rows = [r for r in found["sdk"] if r.get("type") in ("World", "Actor")]
    else:
        rows = [r for r in found["sdk"] + found["game"]
                if find.lower() in r["name"].lower() and type in (None, r.get("type"))]
    lines = []
    for r in rows[:200]:
        name = "::".join(p for p in (r["space"], r.get("type"), r["name"]) if p)
        call = f"({r['args']})" if "args" in r else ""
        lines.append(f"{r.get('returns') or r['kind']} {name}{call}" + (f"  // {r['about']}" if r["about"] else ""))
    return "\n".join(lines) or "Nothing found"


# Assets

@tool("project.add editor.open editor.recover editor.save asset.inspect asset.propose asset.apply asset.reimport", ["path"],
      path=text("A file in the project, or an absolute path elsewhere on this computer (the person confirms)"),
      name=text("Name in the game for a file from elsewhere"),
      entry=dict(type="object", description="Settings to save instead of the usual ones, as asset_read shows them: "
                 "type, name, file, frame, bpp, transparent, dither, tiles and others from sdk_docs assets"),
      reimport=flag("Take the original file again"))
def asset_add(s, path, name="", entry=None, reimport=False):
    """Make a PNG, OBJ model, CSV map, font, WAV, song or translations file an asset of the game, or change its settings. A model from elsewhere brings the colours and PNG textures of its MTL file; its materials can also be set in the entry, and the reply counts its triangles. First put the file in the project with file_write. A sprite then has an ID for Sprite components."""
    s.save()
    if Path(path).is_absolute():
        path = s.call("project.add", kind="asset", folder="assets", source=path, name=name)["path"]
    elif reimport:
        return about(s.call("asset.reimport", path=path))
    found = s.call("asset.inspect", path=path)
    if entry is not None:
        known = next((a["entry"]["name"] for a in found["assets"]
                      if a["entry"]["name"] == entry.get("name") or len(found["assets"]) == 1), None)
        s.call("asset.apply", entry=dict(entry, file=entry.get("file", path)), name=known)
    elif not found["assets"]:
        proposed = s.call("asset.propose", path=path)
        if proposed is None:
            raise Failure("This file needs entry settings. Possible types: " + ", ".join(found["types"] or ["none"]))
        s.call("asset.apply", entry=proposed)
    return about(s.call("asset.inspect", path=path))


def about(found):
    """An inspected file without the raw data, with pictures of its sprites."""
    raw = ("variants", "palette", "peaks", "bits", "codes", "advances", "cells", "textures", "pixels", "vertices", "faces")
    def small(value):
        return {k: small(v) for k, v in value.items() if k not in raw} if isinstance(value, dict) else value
    rows = [{**a, "result": small(a["result"])} if "result" in a else a
            for a in found["assets"]]
    pictures = [drawn(a["result"]) for a in found["assets"] if "result" in a]
    return [json.dumps(dict(found, assets=rows), ensure_ascii=False), *(p for p in pictures if p)]


@tool("asset.listen", ["name"], name=text("The name of a sound or song asset"),
      volume=dict(type="integer", minimum=0, maximum=15, description="As in the Sound component; 12 for a sound and 15 for a song when left out"),
      pan=dict(type="integer", minimum=-100, maximum=100, description="-100 left, 0 centre, 100 right"))
def asset_listen(s, name, volume=None, pan=0):
    """Play a sound or song with the console's mixer into a WAV file. Returns its path, length and the loudest value of each side, 0 to 1: 0 is silence, 1 may be distorted."""
    import array
    import sys
    import wave
    path = s.call("asset.listen", name=name, volume=volume, pan=pan)
    with wave.open(path) as sound:
        rate, sides = sound.getframerate(), sound.getnchannels()
        data = array.array("h", sound.readframes(sound.getnframes()))
    if sys.byteorder == "big":
        data.byteswap()
    peaks = [round(max(map(abs, data[i::sides]), default=0) / 32768, 3) for i in range(sides)]
    return dict(path=path, seconds=round(len(data) / sides / rate, 2), loudest=peaks)


@tool("asset.inspect asset.preview", ["path"], path=text("A file in the project"),
      entry=dict(type="object", description="Settings to try without saving, as in asset_add"))
def asset_read(s, path, entry=None):
    """What a file is in the game: settings, its size in the package, warnings, and a picture of the converted sprite."""
    found = s.call("asset.inspect", path=path)
    if entry is not None:
        known = next((a["entry"]["name"] for a in found["assets"] if a["entry"]["name"] == entry.get("name")), None)
        entry = dict(entry, file=entry.get("file", path))
        found["assets"] = [dict(entry=entry, id=None, result=s.call("asset.preview", entry=entry, name=known))]
    return about(found)


def standard():
    """The engine's palette of a game without its own: 16 colours, a cube and a grey ramp."""
    named = (0x000000, 0x1d2b53, 0x7e2553, 0x008751, 0xab5236, 0x5f574f, 0xc2c3c7, 0xfff1e8,
             0xff004d, 0xffa300, 0xffec27, 0x00e436, 0x29adff, 0x83769c, 0xff77a8, 0xffccaa)
    return [bytes((c >> 16, c >> 8 & 255, c & 255)) for c in named] \
        + [bytes((n // 36 * 51, n // 6 % 6 * 51, n % 6 * 51)) for n in range(216)] \
        + [bytes([i * 255 // 23] * 3) for i in range(24)]


def drawn(result):
    """The frames of a converted sprite, one under another, on grey where it is transparent."""
    art = (result.get("variants") or {}).get("color")
    if art is None:
        return None
    colours = [rgb(p) for p in result["palette"]] if result.get("palette") else standard()
    width, height, wide = art["width"], art["height"] * min(art["frames"], 16), art["bpp"] == 8
    stride = width if wide else (width + 1) // 2
    data = base64.b64decode(art["data"])
    rows = bytearray()
    for y in range(height):
        for x in range(width):
            byte = data[y * stride + (x if wide else x // 2)]
            index = byte if wide else byte & 15 if x & 1 else byte >> 4
            rows += b"\x60\x60\x60" if index == art["transparent"] or index >= len(colours) else colours[index]
    return image(png(width, height, bytes(rows), max(1, min(8, 512 // max(width, height)))))


@tool("asset.remove editor.open editor.recover editor.save", ["name"], name=text("The name of the asset"))
def asset_remove(s, name):
    """Remove an asset from the game; its file stays. The person confirms in Arclet Studio."""
    s.save()
    s.call("asset.remove", name=name)
    return dict(removed=name)


# The running game

@tool("editor.open editor.recover editor.save core.info session.start editor.run session.stop devices.list project.build "
      "core.state release.fetch",
      display=choice("Color 320x240 or Mono 128x64", "color", "mono"),
      scene=text("Start from this scene of the draft instead of the start scene"),
      players=dict(type="array", items=dict(type="integer"), minItems=2, maxItems=2,
                   description="Two test players side by side, for a game with matches"),
      language=choice("The console's language, en by default", "en", "uk"),
      runtime=flag("Run the game's server code too"),
      wait_ms=number("How long to let it run before the picture, 700 by default", minimum=0, maximum=30000),
      target=choice("host: the simulator. device: a virtual console with the real system and memory limits. "
                    "usb: the connected console, the person confirms, and there is no picture. "
                    "In Local every target has its own services and players, without the internet or an account", "host", "usb", "device"),
      device=text("The virtual console's id from devices; without it, the only one"),
      pair=text("A second console with the same game, for matches and ESP-NOW: a virtual one, or in Local usb. They are players 1 and 2"),
      service=choice("Development only: the service to reach when the game uses both", "database", "storage"))
def run(s, display="color", scene=None, players=None, runtime=False, wait_ms=700, target="host", language="en", device=None, pair=None, service=None):
    """Save, compile and start the game, replacing one that runs, and show its screen. Compiler errors come back by file and line. The game keeps running in real time between calls."""
    stop(s)
    s.save()
    development, note = s.call("core.state")["environment"] == "Development", None
    if development and target == "host":
        raise Failure("Development runs on a virtual console or on Breadboard Mono by USB. Use target device or usb, or go back to Local with services")
    if target != "host":
        if pair == "usb" and development:
            raise Failure("Development pairs two virtual consoles")
        found = s.call("devices.list")
        if target == "device":
            known = {c["id"]: c for c in found["consoles"]}
            if device is None and len(known) == 1:
                device = next(iter(known))
            if device not in known:
                raise Failure("Choose a virtual console, or make one with devices: " +
                              (", ".join(f"{c['id']} {c['name']}" for c in known.values()) or "none yet"))
            params = dict(target="qemu", device=device)
            if pair and pair != "usb" and pair not in known:
                raise Failure("Choose another virtual console for the second player")
        else:
            params = dict(target="usb", port=only_port(found["ports"]))
            if pair and pair not in {c["id"] for c in found["consoles"]}:
                raise Failure("Choose a virtual console for the second player")
        if pair:
            params["pair"] = only_port(found["ports"]) if pair == "usb" else pair
        if development:
            fetched = ask_server(s, "fetch", target=params["target"])
            if fetched.get("changed"):
                note = "The sources changed since this version was uploaded; the console runs the uploaded ones"
            params["service"] = service
        else:
            s.operation("project.build")  # never an older game than the sources
        s.running = s.operation("session.start", **params)
        if s.running["event"] != "running":
            raise Failure("The game ended at once\n" + s.lines(s.running["operation"]))
        if target == "usb" and not pair:
            return dict(running=True, target=target, **({"note": note} if note else {}))
        s.link.wait(lambda e: e.get("operation") == s.running["operation"] and e["event"] in END, wait_ms / 1000)
        return [s.look(), s.lines(s.running["operation"]) or "Running"]
    if scene is not None:
        s.running = s.operation("editor.run", scene=scene, display=display, language=language)
    else:
        params = dict(display=display, language=language)
        if runtime:
            params["service"] = "runtime"
        if players:
            params["players"] = players
        s.running = s.operation("session.start", **params)
    if s.running["event"] != "running":
        raise Failure("The game ended at once\n" + s.lines(s.running["operation"]))
    s.link.wait(lambda e: e.get("operation") == s.running["operation"] and e["event"] in END, wait_ms / 1000)
    return [s.look(), s.lines(s.running["operation"]) or "Running. The console is empty"]


@tool("session.input", ["steps"], steps=dict(type="array", minItems=1, maxItems=50, description="One after another",
      items=dict(type="object", additionalProperties=False, properties=dict(
          buttons=dict(type="array", items=choice("", *BUTTONS), description="Held together; empty to wait"),
          touch=dict(type="array", items=dict(type="integer"), minItems=2, maxItems=2,
                     description="A finger at [x, y] of the 320x240 color panel; steps in a row that have it are a drag"),
          ms=number("How long, 120 by default", minimum=20, maximum=10000)))),
      player=number("The player, when two are running"))
def press(s, steps, player=None):
    """Press buttons or touch the panel in the running simulator, release and show the screen. Example: [{"buttons":["RIGHT"],"ms":600},{"buttons":["RIGHT","A"],"ms":200},{"touch":[160,120]}]."""
    s.look(player)
    who = {} if player is None else dict(player=player)
    if "clients" in s.running and player is None:
        raise Failure("Choose the player")
    number = s.running["operation"]
    try:
        for step in steps:
            mask = sum(1 << BUTTONS.index(b) for b in set(step.get("buttons", ())))
            finger = dict(touch=step["touch"]) if "touch" in step else {}
            s.call("session.input", operation=number, buttons=mask, **finger, **who)
            time.sleep(step.get("ms", 120) / 1000)
    finally:
        if s.ended() is None:
            s.call("session.input", operation=number, buttons=0, **who)
    time.sleep(.1)
    return [s.look(player), s.lines(number, 10) or "The console is empty"]


@tool("core.state", player=number("The player, when two are running"))
def screenshot(s, player=None):
    """The screen of the running game now."""
    return [s.look(player)]


@tool("play.control play.state play.change play.changes play.keep core.state editor.open editor.recover", ["action"],
      action=choice("state: the scene with its objects and script values; change: set one value in the running game only; "
                    "changes: what was changed so; keep: carry changes into the scene draft",
                    "state", "pause", "step", "resume", "change", "changes", "keep"),
      slot=number("change: the object's slot from state, or -1 for one of `numbers` of the whole game"), field=text("change: x, y, state, visible or a script value; with slot -1 the name of the number"),
      value=dict(type=["integer", "boolean"], description="change: the new value"),
      numbers=dict(type="array", items=dict(type="integer"), description="keep: places in the list of changes; all by default"),
      player=number("The player, when two are running"))
def play(s, action, slot=None, field=None, value=None, numbers=None, player=None):
    """Look into the running simulator: pause it, go one frame at a time, read and change values of objects. The scene in the editor stays as it was unless you keep changes. A changed value works from the next frame."""
    if action == "changes":
        return s.call("play.changes")
    if action == "keep":
        s.scenes()
        result = s.call("play.keep", changes=numbers)
        if not result["applied"]:
            raise Failure(result["diagnostic"]["reason"])
        return result
    if s.ended():
        s.look(player)
    who = dict(operation=s.running["operation"], **({} if player is None else dict(player=player)))
    if action == "state":
        return s.call("play.state", **who)
    if action == "change":
        if None in (slot, field, value):
            raise Failure("Give slot, field and value")
        return s.call("play.change", slot=slot, field=field, value=value, **who)
    s.call("play.control", action=action, **who)
    return [s.look(player)]


@tool("session.stop core.state")
def stop(s):
    """Stop the running game or build, also one the person started."""
    number = s.call("core.state")["operation"]
    if number is not None:
        s.call("session.stop", operation=number)
    s.running = None
    return dict(stopped=number is not None)


@tool("logs.list", lines=number("How many of the last lines, 100 by default", minimum=1, maximum=1000))
def console(s, lines=100):
    """What games wrote with log(), and how the last sessions ended."""
    ends = [e for e in s.call("logs.list") if e["event"] in ("failed", "finished", "cancelled")][-3:]
    return "\n".join([s.lines(count=lines) or "No output", *(
        f"[session {e['operation']} {e['event']}] {problems(e) if e['event'] == 'failed' else 'exit code ' + str(e.get('exitCode', 0)) if e['event'] == 'finished' else ''}"
        for e in ends)])


@tool("devices.list devices.create devices.rename devices.account devices.reset devices.remove",
      action=choice("list by default. create: a new virtual console; reset: erase its games and saves, the person confirms; "
                    "remove: delete it, the person confirms; account: who plays on it in Development", "list", "create", "rename", "account", "reset", "remove"),
      hardware=choice("create: which console", "breadboard-mono", "kodeck-v05", "h1"),
      name=text("create, rename: its name"), id=text("rename, account, reset, remove: which virtual console"),
      account=choice("account: test is Player 1, or Player 2 on the second console, and needs no registration; own is the Arclet ID signed in on the console", "test", "own"))
def devices(s, action="list", hardware=None, name=None, id=None, account="test"):
    """Consoles that run can start: the ones connected by USB and virtual ones with the real Arclet OS."""
    if action == "create":
        return s.call("devices.create", hardware=hardware, name=name)
    if action == "rename":
        s.call("devices.rename", id=id, name=name)
    elif action == "account":
        s.call("devices.account", id=id, account=account)
    elif action != "list":
        s.call("devices." + action, id=id)
    return s.call("devices.list")


@tool("console.games console.install console.remove project.build devices.list",
      action=choice("games by default. install: build this game and keep it on the console, the person confirms; "
                    "remove: delete one with its saves, the person confirms", "games", "install", "remove"),
      port=text("The USB port from devices; without it, the only one"), id=text("remove: the id from games, dev.<game>"))
def console_games(s, action="games", port=None, id=None):
    """The developer's games on a real console connected by USB. It restarts the console. If developer mode is off, only the person can turn it on, on the console itself."""
    if port is None:
        port = only_port(s.call("devices.list")["ports"])
    if action == "install":
        s.save()
        s.operation("project.build")
    return s.operation("console." + action, port=port, **(dict(id=id) if action == "remove" else {}))["console"]


@tool("tools.install tools.remove tools.check cache.clear", action=choice("list by default. install, remove: the person confirms. "
      "clear_cache: the next build compiles everything again",
                                                             "list", "install", "remove", "clear_cache"),
      name=choice("emulator: for virtual consoles. device: the compiler for virtual and real consoles. "
                  "server: what builds and runs server code of a game", "emulator", "device", "server"))
def build_tools(s, action="list", name=None):
    """The compilers and the emulator Studio looks after: what is ready, how much space it takes, install or remove."""
    if action == "clear_cache":
        s.call("cache.clear")
    elif action != "list" and name is None:
        raise Failure("Name the tool")
    if action == "install":
        s.operation("tools.install", timeout=3600, name=name)
    elif action == "remove":
        s.call("tools.remove", name=name)
    return s.call("tools.check")


# Services and test players

@tool("services.read environment.set", environment=choice(
      "Switch first. Local keeps everything on this computer. Development uses the real test services of the game with the "
      "person's account, so the person confirms", "Local", "Development"),
      service=choice("Local only: what this service holds", "database", "storage", "achievements", "matchmaking", "runtime"))
def service_data(s, environment=None, service=None):
    """The services the game declares, where each one runs, and with `service` its test data: collections with documents or files, or achievements. Server code keeps its data in Database and Files."""
    if environment:
        s.call("environment.set", name=environment)
    return s.call("services.read", service=service)


@tool("inspector.list database.request storage.request achievements.list achievements.connection achievements.sync",
      service=choice("Without it, the last requests the game made", "database", "storage", "achievements"),
      action=choice("database, storage: get, put, delete. achievements: list, sync, online, offline",
                    "get", "put", "delete", "list", "sync", "online", "offline"),
      collection=text("Collection name"), key=text("Document or file key"),
      schema=number("Schema number to write"), revision=number("Expected revision, 0 for a new one"),
      document=text("database: the JSON text"), data=text("storage: base64 of the file"))
def services(s, service=None, action="get", collection=None, key=None, schema=0, revision=0, document="", data=""):
    """The local test services of the game: the timeline of its requests, or a direct request as the selected test player. Nothing leaves this computer."""
    if service is None:
        return s.call("inspector.list")[-50:]
    if service == "achievements":
        if action in ("online", "offline"):
            return s.call("achievements.connection", online=action == "online")
        return s.call("achievements.sync" if action == "sync" else "achievements.list")
    params = dict(document=document) if service == "database" else dict(data=data)
    return s.call(service + ".request", action=action, collection=collection, key=key, schema=schema, revision=revision, **params)


@tool("core.state player.add player.select data.reset players.reset", ["action"],
      action=choice("reset deletes all local saves and service data, or in Development what Player 1 and 2 of virtual consoles saved on the server (the person confirms)", "list", "add", "select", "reset"),
      player=number("Player number to select"))
def players(s, action, player=None):
    """Test players of this project and their local data."""
    if action == "select":
        return s.call("player.select", player=player)
    if action == "reset" and s.call("core.state")["environment"] == "Development":
        return s.call("players.reset")
    return s.call(dict(list="core.state", add="player.add", reset="data.reset")[action])


@tool("performance.read", last=number("How many of the last seconds, 60 by default", minimum=1, maximum=600),
      player=number("Which player of a paired session"))
def performance(s, last=60, player=None):
    """How the running or last game performs, by second: FPS, frame time, how long the game works on a frame, its longest work without a pause, drawing, its heap, free memory and stack. `tasks` is what each part of Arclet OS takes on a virtual or real console: processor in percent of all cores, memory in bytes, least free stack; `network` is Arclet Network with TLS, `wifi` (`emac_rx` on a virtual console) and `tcpip` the radio and TCP/IP, `loop` the system itself. `missing` tells why a value is absent: the simulator cannot measure a console's memory, stack or drawing, and its times are this computer's, so check speed on a virtual or real console."""
    return s.call("performance.read", last=last, player=player)


@tool("profile.start profile.list profile.read profile.pause profile.resume profile.stop profile.compare", ["action"],
      action=choice("start before run with runtime; read any time", "start", "list", "read", "pause", "resume", "stop", "compare"),
      run_id=number("Capture to read; the last one by default"), before=number("compare: the first capture"),
      after=number("compare: the second capture"))
def profile(s, action, run_id=None, before=None, after=None):
    """Capture and read timing, traffic and memory of the game's server code in a local session."""
    if action == "read":
        return s.call("profile.read", run=run_id)
    if action == "compare":
        return s.call("profile.compare", before=before, after=after)
    return s.call("profile." + action)


# The SDK and the server

@tool("sdk.catalog sdk.install sdk.select sdk.remove session.stop editor.open editor.recover editor.save", ["action"],
      action=choice("use changes the version of this game; remove deletes an installed version (the person confirms)",
                    "list", "install", "use", "remove"), version=text("Exact version, for example 0.2.11"))
def sdk_versions(s, action, version=None):
    """SDK versions on this computer and published ones, and the version this game is pinned to."""
    if action == "list":
        return s.call("sdk.catalog")
    if version is None:
        raise Failure("Give the version")
    if action == "install":
        s.operation("sdk.install", version=version)
        return dict(installed=version)
    if action == "use":
        s.save()
        return s.call("sdk.select", version=version)
    s.call("sdk.remove", version=version)
    return dict(removed=version)


# Git

@tool("git.state git.log git.show git.compare git.branches git.conflict", view=choice(
      "status by default: the branch and changed files. diff: what changed in `path`, now or in `commit`. log: commits, of `path` "
      "if given. show: files of `commit`. conflict: the parts of `path` both sides changed.",
      "status", "diff", "log", "show", "branches", "conflict"),
      path=text("A file of the project"), commit=text("Commit ID"), skip=number("log: how many commits to pass over", minimum=0))
def git_view(s, view="status", path=None, commit=None, skip=0):
    """The git repository of the game. Changes of scenes come by objects and fields. Unsaved edits are not in it: save first."""
    if view in ("diff", "conflict") and path is None or view == "show" and commit is None:
        raise Failure("Give `path`" if view != "show" else "Give `commit`")
    if view == "status":
        return s.call("git.state")
    if view == "log":
        return s.call("git.log", path=path, skip=skip)
    if view == "show":
        return s.call("git.show", commit=commit)
    if view != "diff":
        return s.call("git.branches") if view == "branches" else s.call("git.conflict", path=path)
    found = s.call("git.compare", path=path, commit=commit)
    if found["kind"] == "image":
        return [{"type": "image", "data": data, "mimeType": "image/png"} for data in found["images"] if data]
    if found["kind"] == "text":
        rows = found.pop("rows")
        found["diff"] = "\n".join("..." if r[0] == "~" else f"{r[0]}{r[2] or r[1]}: {r[3]}" for r in rows[:1000])
    return found


@tool("git.init git.commit git.discard git.restore git.switch git.merge git.abort git.resolve git.fetch git.pull git.push git.publish git.link "
      "editor.open editor.recover editor.save", ["action"], action=choice(
      "The person confirms each but fetch. commit: `paths` with `message`; a merge takes every file. discard: `paths` as in the "
      "last commit, new files are deleted. restore: `path` as in `commit`. switch, new_branch, merge: `name`. resolve: `picks` for "
      "the parts of `path`. abort: give the merge up. pull joins what is on the server, push sends the commits. "
      "publish makes a new repository on GitHub with the commits: `name`, private unless `public`. link ties the game to the "
      "repository at `url`; `join` when it has other files to keep",
      "init", "commit", "discard", "restore", "switch", "new_branch", "merge", "resolve", "abort", "fetch", "pull", "push", "publish", "link"),
      message=text("What changed and why"), paths=dict(type="array", items=dict(type="string"), description="Files from git_view"),
      path=text("A file of the project"), commit=text("Commit ID"), name=text("Name of a branch, or of the repository to publish"),
      owner=text("publish: an organization; the person by default"), public=flag("publish: everyone can see it"),
      url=text("link: the address of the repository"), join=flag("link: join a repository with another history"),
      picks=dict(type="array", items=dict(type="string", enum=["mine", "theirs", "both"]),
                 description="One for each part of git_view conflict, in order"))
def git_change(s, action, message=None, paths=None, path=None, commit=None, name=None, picks=None,
               owner=None, public=False, url=None, join=False):
    """Change the git repository of the game: commits, branches, merging, the server. History is never rewritten."""
    s.save()
    if action in ("fetch", "pull", "push"):
        s.operation("git." + action)
    elif action == "publish":
        s.operation("git.publish", name=name, owner=owner, private=not public)
    elif action == "link":
        s.operation("git.link", url=url, join=join)
    else:
        given = dict(init={}, abort={}, commit=dict(message=message, paths=paths), discard=dict(paths=paths),
                     restore=dict(path=path, commit=commit), switch=dict(name=name), new_branch=dict(name=name, create=True),
                     merge=dict(name=name), resolve=dict(path=path, picks=picks))[action]
        s.call("git." + dict(new_branch="switch").get(action, action), **given)
    return s.call("git.state")


@tool("sdk.docs", guide=text("Name of a guide; without it, their list"))
def sdk_docs(s, guide=None):
    """The guides of the SDK version this game uses: scenes, 2d, 3d, api, assets, game-ui, simulator and others."""
    result = s.call("sdk.docs", name=guide)
    return result.get("text") or result


@tool("listing.read listing.write listing.image listing.capture core.state",
      values=dict(type="object", description="Fields to change", additionalProperties=False, properties=dict(
          name=dict(type="object", description="en up to 31 bytes, uk up to 47"),
          description=dict(type="object", description="en and uk texts, up to 4000 bytes each"),
          genre=text("One of `genres` in the reply"), author=text("Shown as the author"),
          version=text("Raise it before new sources are uploaded, for example 1.0.1"),
          icon=text("Picture in the project, shown as 16x16 on consoles"), cover=text("Picture in the project, 2:1"),
          screenshots=dict(type="array", items=dict(type="string"), description="Pictures in the project, in order"))),
      slot=choice("Add the picture `source` here", "icon", "cover", "screenshot"), source=text("PNG or JPEG file, up to 1 MiB"),
      capture=flag("Add what the running simulator shows now as a screenshot"))
def store_page(s, values=None, slot=None, source=None, capture=False):
    """The Store page of the game: read it, change fields, add pictures. `missing` tells what a review needs."""
    if values:
        s.call("listing.write", values=values)
    if slot or source:
        s.call("listing.image", slot=slot, source=source)
    if capture:
        s.ended()
        s.call("listing.capture", operation=s.running["operation"], player=s.running.get("player"))
    return s.call("listing.read")


@tool("account.state release.status release.create release.link release.compare release.sync release.upload release.rebuild release.submit release.queue "
      "editor.open editor.recover editor.save", action=choice(
      "Without it, only the state. create: a project for this game on the server. link: tie it to the existing project `game`. compare: what a sync would send, take or has in conflict. sync: send the Store page. upload: send the "
      "sources of this version and build them for every console. rebuild: failed targets again. submit: send the built version "
      "to review. queue: turn matchmaking of the uploaded build in Development on or off, as `enabled` says; the server keeps it off at "
      "first and then refuses arc::Matchmaking with 409. The person confirms each except compare", "create", "link", "compare", "sync", "upload", "rebuild", "submit", "queue"),
      game=text("link: the Game ID of a project on the server"),
      prefer=dict(type="object", description="sync: which side stays for each field compare shows in conflict",
                  additionalProperties=choice("", "local", "remote")),
      enabled=dict(type="boolean", description="queue: whether players are matched"))
def server_release(s, action=None, game=None, prefer=None, enabled=None):
    """The game on Arclet Network: its project, builds of this version for each console and reviews, when the person is signed in."""
    state = s.call("account.state")
    if not state["signedIn"]:
        raise Failure(state.get("unavailable") or "The person is not signed in to Arclet ID. They can sign in from Arclet Studio: Settings, Account")
    if action in ("upload", "sync", "compare", "link"):
        s.save()
    options = {}
    if action == "link":
        options = dict(game=game)
    elif action == "sync" and prefer:
        options = dict(prefer=prefer)
    elif action == "queue":
        options = dict(enabled=enabled)
    return ask_server(s, action, **options)


def ask_server(s, action=None, **options):
    """One request to Arclet Network and the event that answers it."""
    with s.link.news:
        for event in [e for e in s.link.events if e["event"] == "release"]:
            s.link.events.remove(event)
    s.call("release." + (action or "status"), **options)
    event = s.link.wait(lambda e: e["event"] == "release" and e.get("action") == action, 150)
    if event is None:
        raise Failure("The server did not answer in time")
    if event.get("reason"):
        raise Failure(event["reason"])
    return {k: v for k, v in event.items() if k != "event"}


def content(result):
    """Text and pictures of a tool's answer."""
    rows = result if isinstance(result, list) and any(isinstance(r, dict) and r.get("type") == "image" for r in result) \
        or isinstance(result, list) and result and all(isinstance(r, str) for r in result) else [result]
    return [r if isinstance(r, dict) and r.get("type") == "image" else
            dict(type="text", text=r if isinstance(r, str) else json.dumps(r, ensure_ascii=False)) for r in rows]


def perform(session, name, arguments):
    func = TOOLS.get(name)
    if func is None:
        raise KeyError(name)
    try:
        if not isinstance(arguments, dict) or arguments.keys() - func.schema["properties"].keys():
            raise Failure("Arguments: " + (", ".join(func.schema["properties"]) or "none"))
        missing = set(func.schema["required"]) - arguments.keys()
        if missing:
            raise Failure("Missing: " + ", ".join(sorted(missing)))
        session.connect()
        session.uses = func.uses | {"core.state", "session.stop", "logs.list"}
        return dict(content=content(func(session, **arguments)))
    except Failure as error:
        reason = str(error)
    except (OSError, ValueError, KeyError, TypeError, IndexError, AttributeError) as error:
        reason = f"{type(error).__name__}: {error}"
    return dict(content=[dict(type="text", text=reason)], isError=True)


def describe():
    return [dict(name=name, description=inspect.cleandoc(func.__doc__), inputSchema=func.schema) for name, func in TOOLS.items()]


def serve(session, source, send):
    """Answer the client. Tool calls run in order, away from the reader, so a ping is never late."""
    work = queue.Queue()
    dropped = set()

    def reply(ident, **body):
        send(dict(jsonrpc="2.0", id=ident, **body))

    def worker():
        while (item := work.get()) is not None:
            ident, params = item
            if ident in dropped:
                continue
            try:
                result = dict(result=perform(session, params["name"], params.get("arguments") or {}))
            except KeyError:
                result = dict(error=dict(code=-32602, message="Unknown tool"))
            except Exception as error:  # one broken call must not end the session
                result = dict(error=dict(code=-32603, message=f"Internal error: {type(error).__name__}"))
            if ident not in dropped:
                reply(ident, **result)

    thread = threading.Thread(target=worker)
    thread.start()
    try:
        for line in source:
            if not line.strip():
                continue
            try:
                message = json.loads(line)
                method, ident = message.get("method"), message.get("id")
                params = message.get("params") or {}
            except (ValueError, RecursionError, AttributeError):
                reply(None, error=dict(code=-32700, message="Parse error"))
                continue
            if method == "notifications/cancelled":
                dropped.add(params.get("requestId"))
            if ident is None or method is None:
                continue
            if method == "initialize":
                client = params.get("clientInfo") or {}
                session.name = str(client.get("title") or client.get("name") or "MCP")
                asked = params.get("protocolVersion")
                from importlib.metadata import version
                reply(ident, result=dict(protocolVersion=asked if asked in PROTOCOLS else PROTOCOLS[0],
                                         capabilities=dict(tools={}), instructions=INSTRUCTIONS,
                                         serverInfo=dict(name="arclet", title="Arclet Studio",
                                                         version=version("arclet-studio-core"))))
            elif method == "ping":
                reply(ident, result={})
            elif method == "tools/list":
                reply(ident, result=dict(tools=describe()))
            elif method == "tools/call":
                work.put((ident, params))
            else:
                reply(ident, error=dict(code=-32601, message="Method not found"))
    finally:
        work.put(None)
        thread.join(5)
        session.close()


def main(argv):
    parser = argparse.ArgumentParser(prog="arclet mcp", description="MCP server for one game project, on standard input and output")
    parser.add_argument("project", nargs="?", type=Path, default=".")
    root = parser.parse_args(argv).project.resolve()
    if not (root / "game.json").is_file():
        raise ValueError(f"{root} has no game.json. Give the folder of an Arclet game")
    lock = threading.Lock()
    output = sys.stdout.buffer

    def send(message):
        with lock:
            output.write(json.dumps(message, ensure_ascii=False, allow_nan=False).encode() + b"\n")
            output.flush()

    serve(Session(root), platform_io.private_input(), send)
    return 0
