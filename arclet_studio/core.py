"""One trusted local Studio workspace, with one active operation at a time."""
from collections import deque
from contextlib import closing
import base64
import hashlib
import json
import os
import secrets
import time
from importlib.metadata import version
from pathlib import Path
import subprocess
import sys
import tempfile
import threading

import arclet_sdk as sdk
from . import object_cache
from . import assets, components, devices, files, git, github, hints, listing, objects, picture, play, projects, platform_io, scenes, services, settings, space, tools
from .console import SOUND
from .inspector import Inspector
from .account import Account, CHIPS
from .agent import Agents
from .performance import Performance
from .profiler import Profiler
from .achievements import Achievements, declarations
from .database import configuration, Database, LIMIT, FILE_LIMIT


class Busy(ValueError):
    pass


class Job:
    def __init__(self, number, params, notify):
        self.number = number
        self.target = params.get("target")
        self.notify = notify
        self.cancelled = False
        self.running = False
        self.work = tempfile.TemporaryDirectory(prefix="studio-job-")
        self.media = Path(self.work.name) / "media"
        self.dimensions = None
        self.screens, self.sizes = {}, {}
        try:
            if "preview" in params:
                from .scene_preview import prepare
                editor, selected = params.pop("preview")
                folder = Path(self.work.name) / "preview"
                folder.mkdir()
                prepare(editor, folder, selected)
                params["root"] = str(folder)
                params["saves"] = self.work.name
            params["work"] = self.work.name
            if self.target in ("qemu", "usb"):
                for client in params.get("clients", [params]):
                    if not client.get("device"):
                        continue  # a console on USB has its own screen
                    kind = devices.HARDWARE[devices.read(client["device"])["hardware"]]
                    size = dict(width=kind.width, height=kind.height)
                    path = self.media
                    if "clients" in params:
                        path = path.with_name(f"media-{client['player']}")
                        self.screens[client["player"]] = path
                        self.sizes[client["player"]] = size
                        client.update(size)
                    else:
                        self.dimensions = size
                    with path.open("xb") as file:
                        file.truncate(8 + 2 * (8 + kind.width * kind.height * 2 + SOUND))
                    client["media"] = str(path)
            if self.target == "host":
                width, height = (128, 64) if params["display"] == "mono" else (320, 240)
                self.dimensions = dict(width=width, height=height)
                for client in params.get("clients", [params]):
                    path = self.media
                    if "clients" in params:
                        path = path.parent / str(client["player"]) / "media"
                        path.parent.mkdir()
                        self.screens[client["player"]] = path
                    with path.open("xb") as file:
                        file.truncate(8 + 2 * (8 + width * height * 2 + SOUND))
                    client["media"] = str(path)
                    with (path.parent / "play").open("xb") as file:
                        file.truncate(play.SIZE)
                    client["play"] = str(path.parent / "play")
                    if params["display"] == "color":  # a mono console has no touch panel
                        client["touch"] = str(path.parent / "touch")
                        Path(client["touch"]).write_bytes(bytes(4))
            # Windows still gives Python a legacy code page; paths and sources are UTF-8.
            # An installed Core is isolated: a project folder must not supply its modules.
            isolated = ["-IB"] if sys.flags.isolated else []
            self.proc = subprocess.Popen([sys.executable, "-X", "utf8", *isolated, "-m", "arclet_studio.worker"],
                                         env=dict(os.environ, PYTHONUTF8="1"),
                                         stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                         stderr=subprocess.DEVNULL, **platform_io.worker_options())
            self.proc.stdin.write(json.dumps(params).encode() + b"\n")
            self.proc.stdin.flush()
        except BaseException:
            if hasattr(self, "proc"):
                self.proc.kill()
                self.proc.wait()
            self.work.cleanup()
            raise
        self.reader = threading.Thread(target=self.monitor)
        self.reader.start()

    def monitor(self):
        result = dict(event="failed", reason="Worker exited unexpectedly")
        try:
            with self.proc.stdout:
                for line in self.proc.stdout:
                    data = json.loads(line)
                    if data["event"] in ("finished", "failed"):
                        result = data
                    elif not self.cancelled:
                        if data["event"] == "running":
                            self.running = True
                            if self.dimensions:
                                data.update(self.dimensions)
                        self.notify(data)
        finally:
            self.proc.wait()
            self.running = False
            self.proc.stdin.close()
            self.work.cleanup()
            self.notify(dict(event="cancelled") if self.cancelled else result)

    def stop(self):
        if self.proc.poll() is None:
            self.cancelled = True
            platform_io.stop_worker(self.proc)
        self.reader.join()

    def live(self, player=None):
        """The Play Mode block of a running simulator."""
        if self.target != "host":
            raise ValueError("Only the simulator can pause and show the scene")
        if not self.running:
            raise Busy("Wait for running")
        if self.screens and player not in self.screens:
            raise ValueError("Select a player in this paired session")
        return play.Live(self.screens.get(player, self.media).parent / "play")

    def input(self, buttons=None, key=None, player=None, touch=None):
        if player is not None or self.screens and key != "Q":  # HOME ends the game for both
            if type(player) is not int or player not in self.screens:
                raise ValueError("Select a player in this paired session")
        if not self.running:
            raise Busy("Wait for running")
        if self.target == "host" or key is None and (self.target == "qemu" or self.screens):
            if type(buttons) is not int or not 0 <= buttons <= 65535 or key is not None:
                raise ValueError("Expected a 16-bit buttons mask")
            media = self.screens.get(player, self.media)
            finger = media.with_name("touch")
            if touch is not None:
                if self.target != "host" or not finger.exists():
                    raise ValueError("Only the simulator of a color console has a touch panel")
                size = self.dimensions
                if (type(touch) is not list or len(touch) != 2 or any(type(v) is not int for v in touch) or
                        not (0 <= touch[0] < size["width"] and 0 <= touch[1] < size["height"])):
                    raise ValueError("Expected touch as [x, y] on the panel")
            if self.target == "host" and finger.exists():
                with finger.open("r+b", buffering=0) as file:
                    file.write((1 << 31 | touch[0] << 16 | touch[1] if touch else 0).to_bytes(4, sys.byteorder))
            with media.open("r+b", buffering=0) as file:
                file.seek(4)
                file.write(buttons.to_bytes(4, sys.byteorder))
        else:
            if not isinstance(key, str) or len(key) != 1 or key not in "UDLRABQ" or buttons is not None or touch is not None:
                raise ValueError("Expected U/D/L/R/A/B/Q")
            self.proc.stdin.write(key.encode())
            self.proc.stdin.flush()


class Core:
    def __init__(self, notify):
        self.notify = notify
        self.root = self.job = self.editor = self.session = None
        self.file_steps = dict(undo=[], redo=[])  # until the scenes are open, and in a game without them
        tools.environment()
        self.number = 0
        self.environment = "Local"
        self.players = [1]
        self.player = 1
        self.inspector = Inspector(notify)
        self.profiler = Profiler(self)
        self.performance = Performance()
        self.account = Account(notify)
        self.logs = deque(maxlen=1000)
        self.played = play.Changes()
        self.lock = threading.Lock()
        # One request at a time, from the window or from an agent.
        self.gate = threading.RLock()
        self.agents = Agents(self)
        self.data = tempfile.TemporaryDirectory(prefix="studio-local-")
        self.databases = tempfile.TemporaryDirectory(prefix="studio-db-")

    def close(self):
        self.agents.close()
        self.account.cancel()
        if self.job:
            self.job.stop()
        self.profiler.clear()
        self.data.cleanup()
        self.databases.cleanup()

    def settled(self):
        """Sources can change: nothing builds from them. A simulator that already runs has its own copy."""
        if not (self.job and self.job.running and self.job.target == "host"):
            self.idle()

    def idle(self):
        if self.job and self.job.reader.is_alive():
            if self.job.proc.poll() is None:
                raise Busy("Cancel the active operation first")
            self.job.reader.join()

    def local(self):
        if self.environment != "Local":
            raise ValueError("Only available in Local")

    def project(self):
        if not self.root:
            raise ValueError("Open a project first")
        return self.root

    def state(self):
        active = self.job and self.job.reader.is_alive()
        return dict(session=self.session if active and self.job.running else None,
                    environment=self.environment, players=self.players if self.environment == "Local" else [],
                    player=self.player if self.environment == "Local" else None,
                    operation=self.job.number if active else None)

    def open(self, path):
        self.idle()
        root = Path(path).resolve()
        result = projects.describe(root)
        if self.root != root:
            if files.stale(root):  # rules of an earlier Studio would mislead the agent
                files.guide(root)
            self.editor, self.file_steps = None, dict(undo=[], redo=[])
            multiplayer = bool(self.services(root) or declarations(root) or sdk.metadata(root).get("sessions"))
            self.data.cleanup()
            self.data = tempfile.TemporaryDirectory(prefix="studio-local-")
            self.players, self.player = [1, 2] if multiplayer else [1], 1
            self.logs.clear()
            self.inspector.clear()
            self.profiler.clear()
            self.performance.clear()
        self.root = root
        return dict(result, features=self.features(root))

    def create(self, path, title=None, sdk=None, template="code", display=None, repository=False):
        self.idle()
        root = projects.create(path, title, sdk, template, display)
        if repository is True:
            git.init(root)
        return self.open(root)

    def version(self, action, **params):
        """A change of the repository. It may replace files of the game, so nothing may be unsaved or build."""
        root = self.project()
        self.settled()
        self.saved_scenes()
        result = getattr(git, action)(root, **params)
        self.editor, self.file_steps = None, dict(undo=[], redo=[])
        return result

    def saved_scenes(self):
        if self.editor is not None and self.editor.dirty():
            raise ValueError("Save the scenes first")

    def version_online(self, action, **params):
        self.saved_scenes()
        if action == "link":
            self.settled()  # joining may bring files
        return self.start("git." + action, **params)

    def github(self, signIn=False):
        """Reads GitHub beside other work. The answer is an event: a person may be signing in for minutes."""
        def read():
            try:
                found = github.read(signIn)
            except Exception as exc:
                found = dict(reason=str(exc), code=getattr(exc, "code", None))
            self.notify(dict(event="github", **found))
        if type(signIn) is not bool:
            raise ValueError("Expected whether to sign in")
        threading.Thread(target=read, daemon=True).start()
        return {}

    def add_file(self, kind, folder="", name="", source=None, object=None):
        root = self.project()
        self.settled()
        editor = lambda: self.current(True) if (root / "studio.json").is_file() else None
        return dict(path=files.add(root, editor, kind, folder, name, source, object))

    def scenes_used(self):
        return (self.project() / "studio.json").is_file()

    def steps(self):
        """What can be undone and redone: edits of the scenes, and changes of files between them."""
        editor = self.editor
        return dict(undo=editor.undo, redo=editor.redo) if editor is not None else self.file_steps

    def file_change(self, action, *args):
        """A change of files. Returns what it did and what takes it back."""
        root = self.project()
        self.settled()
        self.saved_scenes()
        if self.editor is not None and self.editor.pending:
            raise ValueError("Recover or discard the autosave before editing")
        if action == "remove":
            name = f"{time.strftime('%Y%m%d-%H%M%S')}-{root.name}-{secrets.token_hex(2)}"
            result = files.remove(root, *args, files.trash() / name)
            back = "restore", result["trash"]
        else:
            result = getattr(files, action)(root, *args)
            back = (("move", args[1], args[0]) if action == "move"
                    else ("remove", result["path"]))
        old, steps, self.editor = self.editor, self.steps(), None  # its files are not the same any more
        if self.scenes_used():
            try:
                self.editing()
            except ValueError:
                return result, back, self.file_steps  # broken scenes have no history
            self.editor.undo, self.editor.redo = steps["undo"], steps["redo"]
            self.editor.created = old.created if old is not None else set()
            self.file_steps = dict(undo=[], redo=[])
        return result, back, steps

    def change_file(self, action, *args):
        result, back, steps = self.file_change(action, *args)
        steps["undo"].append(back)
        del steps["undo"][:-50]
        steps["redo"].clear()
        return result

    def step(self, direction):
        """Undo or redo the last change: an edit of the scenes, or files that were moved, deleted or copied."""
        try:
            editor = self.editing(True) if self.scenes_used() else None
        except ValueError:
            if not self.file_steps[direction]:
                raise
            editor = None  # the scenes are broken, and taking files back may repair them
        steps = self.steps()
        if not steps[direction]:
            raise ValueError(f"{direction}: empty history")
        last = steps[direction][-1]
        if isinstance(last, dict):
            return editor.step(direction)
        if editor is not None and editor.dirty() and not editor.save()["saved"]:
            raise ValueError("project: files changed on disk; reopen the project")
        result, back, steps = self.file_change(*last)
        steps[direction].pop()
        steps["redo" if direction == "undo" else "undo"].append(back)
        state = self.editor.state() if self.editor is not None else dict(
            files={}, dirty=[], recovery=False, undo=len(steps["undo"]), redo=len(steps["redo"]))
        done = dict(action=last[0], path=result["path"])
        if last[0] == "move":
            done["from"] = last[1]
        return dict(state, file=done)

    def files_listed(self):
        steps = self.steps()
        return dict(files.tree(self.project()), undo=len(steps["undo"]), redo=len(steps["redo"]))

    def search_files(self, text):
        return files.search(self.project(), text)

    def write_file(self, path, text=None, data=None, was=None, create=False):
        root = self.project()
        self.settled()
        return files.write(root, path, text, data, was, create)

    def assets(self, write=False):
        """The assets as saved: the game on disk, or the scene editor's open files."""
        root = self.project()
        if write:
            self.idle()
        return assets.Assets(root, self.current(write) if (root / "studio.json").is_file() else None)

    def current(self, write=False):
        """The scene editor, opened again when its files changed on disk and it holds no edits."""
        editor = self.editing()
        if not editor.pending and not editor.dirty() and editor.compare():
            self.editor = None
        return self.editing(write)

    def features(self, root):
        """What the game declares, so a client can offer only launches that Core accepts."""
        meta = sdk.metadata(root)
        policy = meta.get("sessions")
        policy = policy if isinstance(policy, dict) else {}
        seats = policy.get("max_players")
        seats = seats if type(seats) is int else 0
        runtime = bool(meta.get("server")) and policy.get("wasm") is True and 1 <= seats <= 32
        return dict(services=sorted(self.services(root)), scenes=(root / "studio.json").is_file(), space=space.ready(meta),
                    achievements=bool(declarations(root)), runtime=runtime,
                    pair=seats >= 2 and (runtime or bool(policy.get("relay"))))

    def environment_set(self, name):
        if name not in ("Local", "Development"):
            raise ValueError("Expected Local or Development")
        if name != self.environment:
            if self.job:
                self.job.stop()
            self.logs.clear()
            self.inspector.clear()
            self.profiler.clear()
            self.environment = name
        return self.state()

    def add(self):
        self.local()
        self.idle()
        self.players.append(len(self.players) + 1)
        return self.state()

    def choose(self, player):
        self.local()
        self.idle()
        if type(player) is not int or player not in self.players:
            raise ValueError("Unknown player")
        self.player = player
        return self.state()

    @staticmethod
    def services(root):
        enabled = set()
        meta = sdk.metadata(root)
        for group in ("requires", "uses"):
            options = meta.get(group)
            if isinstance(options, dict) and isinstance(options.get("features"), list):
                if "cloud-database" in options["features"]:
                    enabled.add("database")
                if "cloud-files" in options["features"]:
                    enabled.add("storage")
        return enabled

    def database_path(self, service="database"):
        root = self.project()
        digest = hashlib.sha256(str(root).encode() + b"\0" + projects.describe(root)["id"].encode())
        return Path(self.databases.name) / (digest.hexdigest() + "-" + service + ".sqlite")

    def database_request(self, action, collection, key, schema=0, revision=0, document=""):
        if not isinstance(document, str):
            raise ValueError("Expected JSON text")
        return self.cloud_request("database", action, collection, key, schema, revision, document.encode())

    def storage_request(self, action, collection, key, schema=0, revision=0, data=""):
        if not isinstance(data, str):
            raise ValueError("Expected base64 file data")
        return self.cloud_request("storage", action, collection, key, schema, revision,
                                  base64.b64decode(data, validate=True))

    def cloud_request(self, service, action, collection, key, schema, revision, data):
        self.local()
        self.idle()
        root = self.project()
        if service not in self.services(root) or action not in ("get", "put", "delete"):
            raise ValueError("Expected a declared Local service and action")
        storage = service == "storage"
        self.number += 1
        tags = dict(operation=self.number, environment=self.environment, player=self.player)
        database = Database(self.database_path(service), configuration(root, service), storage=storage)
        with closing(database.db):
            ident = self.inspector.begin(tags, "host", service, action, sdk.metadata(root).get("version"))
            if len(data) > (FILE_LIMIT if storage else LIMIT) or (storage and action == "put" and not data):
                status, schema, revision, body = -98, 0, 0, b""
            else:
                status, schema, revision, body = database.request(
                    self.player, action, collection, key, schema, revision, data)
            self.inspector.transfer(ident, len(data), len(body))
            self.inspector.finish(ident, status)
            payload = {"data": base64.b64encode(body).decode("ascii")} if storage else {"document": body.decode()}
            return dict(code=status, schema=schema, revision=revision, **payload)

    def achievement_state(self, action, online=None):
        self.local()
        if action == "connection" and type(online) is not bool:
            raise ValueError("Expected online boolean")
        root = self.project()
        goals = declarations(root)
        if not goals:
            raise ValueError("Declare achievements in game.json first")
        self.number += 1
        tags = dict(operation=self.number, environment="Local", player=self.player)
        store = Achievements(self.database_path("achievements"), goals, self.player)
        with closing(store.db):
            ident = self.inspector.begin(tags, "host", "achievements", action, sdk.metadata(root).get("version"))
            try:
                state = store.state(online=online, sync=action == "sync" or online is True)
            except Exception:
                self.inspector.finish(ident, "failed")
                raise
            code = -96 if action == "sync" and not state["online"] else 200
            self.inspector.finish(ident, code, achievement=state)
            return dict(code=code, **state)

    def reset_players(self):
        self.idle()
        return self.account.reset_players()

    def reset(self):
        self.local()
        self.idle()
        if self.root:
            for service in self.services(self.root):
                configuration(self.root, service)
            for service in ("database", "storage", "achievements", "runtime"):
                self.database_path(service).unlink(missing_ok=True)
        self.data.cleanup()
        self.data = tempfile.TemporaryDirectory(prefix="studio-local-")
        self.logs.clear()
        self.inspector.clear()
        self.profiler.clear()
        return self.state()

    def start(self, method, **params):
        self.idle()
        free = method in ("sdk.install", "tools.install", "git.clone", "console.games", "console.remove") or params.get("target") == "qemu" and not params["package"]
        root = Path.cwd() if free and not self.root else self.project()
        self.number += 1
        tags = dict(operation=self.number, environment=self.environment, player=self.state()["player"])
        if method == "session.start":
            self.played.clear()
            with self.lock:
                self.performance.begin(self.number, params["target"], params.get("device"))

        request = None
        if method == "project.sync":
            request = self.inspector.begin(tags, "draft", "project", "sync", sdk.metadata(root).get("version"))

        capture = self.profiler.active() if "runtime" in params else None
        if capture:
            if capture.operation is not None:
                raise ValueError("Start a separate profile for each runtime session")
            params["profileRuntime"] = True
            capture.operation = self.number
        live = set()
        pending = {}  # the database or storage request of each player

        def event(data):
            nonlocal request
            if data["event"] == "running" and params.get("development") and "player" in data:
                tags["player"] = data["player"]
            source = dict(tags, player=data["player"]) if "clients" in params and "player" in data else tags
            if data["event"] in ("sample", "runtime.client"):
                if capture:
                    with self.profiler.lock:
                        if data["event"] == "sample":
                            if data["action"] == "rpc":
                                data["requestId"] = request
                            capture.add(data)
                        elif data["player"] in capture.last:
                            capture.last.pop(data["player"])["clientUs"] = data["clientUs"]
                return
            if data["event"] == "runtime.begin":
                request = self.inspector.begin(source, "host", "runtime", data["action"], params["version"])
                return
            if data["event"] == "runtime":
                if data["action"] == "start" and data["code"] == 200:
                    live.add(data["instance"])
                elif data["action"] == "stop":
                    live.discard(data["instance"])
                if data["action"] == "rpc" and request is not None:
                    ident, request = request, None
                else:
                    ident = self.inspector.begin(source, "host", "runtime", data["action"], params["version"])
                self.inspector.transfer(ident, data.get("sent"), data.get("received"))
                self.inspector.finish(ident, data["code"], runtime=data)
                return
            if data["event"] in ("finished", "failed", "cancelled"):
                # The worker process owns all VMs. A cancelled worker cannot emit its final events.
                for instance in sorted(live):
                    ident = self.inspector.begin(tags, "host", "runtime", "stop", params["version"])
                    self.inspector.finish(ident, 500 if data["event"] == "failed" else 200,
                                          runtime=dict(instance=instance))
                live.clear()
                if capture:
                    with self.profiler.lock:
                        capture.stopped = True
            if data["event"] == "matchmaking":
                ident = self.inspector.begin(source, "host", "matchmaking", data["action"], params["version"])
                self.inspector.finish(ident, data["code"], queue_state=data["state"])
                return
            if data["event"] == "achievement":
                action = "unlock" if data["status"] == 1 else "progress"
                ident = self.inspector.begin(source, "host", "achievements", action, params["version"])
                self.inspector.finish(ident, 400 if data["status"] < 0 else 204, achievement=data)
                return
            if data["event"] in ("database.begin", "storage.begin"):
                pending[data.get("player")] = self.inspector.begin(
                    source, params["target"], data["event"].split(".")[0], data["action"], params["version"])
                return
            if data["event"] in ("database.end", "storage.end"):
                ident = pending.pop(data.get("player"), None)
                self.inspector.transfer(ident, data["sent"], data["received"])
                self.inspector.finish(ident, data["code"])
                return
            if data["event"] == "transfer":
                for ident in pending.values() if request is None else (request,):
                    self.inspector.transfer(ident, data.get("sent"), data.get("received"))
                return
            if data["event"] in ("finished", "failed", "cancelled"):
                fallback = {"finished": "success" if method == "project.sync" else "cancelled",
                            "failed": "disconnected", "cancelled": "cancelled"}
                outcome = data.pop("outcome", fallback[data["event"]])
                for ident in ([request] if request is not None else []) + list(pending.values()):
                    self.inspector.finish(ident, outcome)
            if method == "tools.install" and data["event"] == "finished":
                tools.environment()  # builds and consoles of this Studio find it at once
            message = dict(tags, **data)
            if data["event"] == "running":
                self.session = message
            with self.lock:
                if data["event"] == "profile":
                    self.performance.add(data["metrics"], data.get("player"))
                else:
                    self.logs.append({k: v for k, v in message.items()
                                      if k in ("operation", "environment", "player", "event", "exitCode",
                                               "text", "source", "reason", "problems")})
            self.notify(message)

        try:
            self.job = Job(self.number, dict(method=method, root=str(root), **params), event)
        except Exception:
            if request is not None:
                self.inspector.finish(request, "failed")
            raise
        return tags.copy()

    def sync(self, prefer=None, network=None):
        if not projects.provider():
            raise ValueError("Install the Arclet CLI network adapter")
        if prefer not in (None, "local", "remote") or (network is not None and not isinstance(network, str)):
            raise ValueError("Invalid sync options")
        if self.environment == "Development" and not network:
            raise ValueError("Specify the Development server explicitly")
        return self.start("project.sync", prefer=prefer, network=network)

    def sync_listing(self, prefer=None):
        sides = prefer.values() if isinstance(prefer, dict) else [prefer]
        if any(side not in ("local", "remote") for side in sides if prefer is not None):
            raise ValueError("Expected local or remote")
        self.settled()  # the website's changes come back into game.json
        return self.account.request(self.project(), "sync", prefer=prefer)

    def fetch(self, target="usb"):
        if target not in CHIPS:
            raise ValueError("Expected usb or qemu")
        return self.account.request(self.project(), "fetch", chip=CHIPS[target])

    def queue(self, enabled):
        if type(enabled) is not bool:
            raise ValueError("Expected enabled")
        return self.account.request(self.project(), "queue", enabled=enabled)

    def link(self, game):
        self.idle()  # a run and its saves belong to the Game ID
        return self.account.request(self.project(), "link", to=sdk.game_id(game))

    def write_settings(self, values):
        self.settled()
        return settings.write(self.project(), values)

    def write_listing(self, values):
        self.settled()
        return listing.write(self.project(), values)

    def listing_image(self, slot, source):
        self.settled()
        return listing.image(self.project(), slot, source)

    def capture(self, operation, player=None):
        """What the running game shows now, as a screenshot of the Store page."""
        job = self.active(operation)
        size = job.sizes.get(player, job.dimensions)
        if size is None:
            raise ValueError("Select a player in this paired session" if job.sizes else "A console on USB gives no picture")
        width, height = size["width"], size["height"]
        pixels = picture.frame(job.screens.get(player, job.media), width, height)
        return listing.add(self.project(), "screenshot", picture.png(width, height, pixels, 5 if width < 200 else 2))

    def launch(self, target="host", display="mono", frames=0, device=None, port=None, service=None, players=None, language="en", home=False,
               pair=None):
        development = self.environment == "Development"
        if players is not None:
            self.local()
            if (target != "host" or type(players) is not list or len(players) != 2 or
                    any(type(p) is not int or p not in self.players for p in players) or players[0] == players[1]):
                raise ValueError("Expected two distinct Local host players")
            policy = sdk.metadata(self.project()).get("sessions") or {}
            if service != "runtime" and (not policy.get("relay") or policy.get("max_players", 0) < 2):
                raise ValueError("Local matchmaking requires two relay seats")
        if target != "host" and not development and not home and service is None and self.features(self.project())["runtime"]:
            service = "runtime"  # a console asks for its server as soon as the game does
        if service == "runtime":
            self.local()
            meta = sdk.metadata(self.project())
            policy = meta.get("sessions") or {}
            if (not meta.get("server") or not isinstance(policy, dict) or policy.get("wasm") is not True
                    or type(policy.get("max_players")) is not int or not 1 <= policy["max_players"] <= 32):
                raise ValueError("Declare server and WASM sessions in game.json first")
            if (players or pair) and policy["max_players"] < 2:
                raise ValueError("Runtime requires two seats")
        elif not development and service is not None:
            raise ValueError("Service selection requires Development")
        if development and target not in ("usb", "qemu"):
            raise ValueError("Development needs a virtual console, or Breadboard Mono over USB")
        if pair is not None and (target == "host" or home or type(pair) is not str or pair in (device, port)):
            raise ValueError("Expected a second console")
        if pair and development and (target != "qemu" or self.plugged(pair)):
            raise ValueError("Development pairs virtual consoles")
        if home:
            if target != "qemu" or players or service or port or frames:
                raise ValueError("Only a virtual console starts without a game")
            self.emulated(device)
            return self.start("session.start", target=target, device=device, package=None)
        root = self.project()
        project = sdk.Project.open(root)
        if target == "host":
            if (display not in ("mono", "color") or language not in ("en", "uk") or type(frames) is not int
                    or not 0 <= frames <= 2147483647 or port or device):
                raise ValueError("Invalid host options")
            def saves_for(player):
                path = Path(self.data.name) / str(player) / project.id
                path.mkdir(parents=True, exist_ok=True)
                return str(path)
            options = self.local_services(root, service)
            if declarations(root):
                options.update(awards=str(self.database_path("achievements")), player=self.player,
                               version=sdk.metadata(root).get("version"))
            if players:
                options.update(clients=[dict(player=p, saves=saves_for(p)) for p in players],
                               version=sdk.metadata(root).get("version"))
            else:
                options.update(saves=saves_for(self.player))
            return self.start("session.start", target=target, display=display, frames=frames, language=language, **options)
        if frames or display != "mono":
            raise ValueError("frames and display apply only to the host simulator")
        if target == "usb":
            if development:
                service = self.cloud(root, service)
            if device is not None or not self.plugged(port):
                raise ValueError("Choose a detected USB port")
        elif target == "qemu":
            if port is not None:
                raise ValueError("Choose a virtual console or a USB port, not both")
            self.emulated(device)
            if development:
                service = self.cloud(root, service)
        else:
            raise ValueError("Unknown target")
        package = root / "build" / (project.id + (".development.arc" if development else ".arc"))
        if not package.is_file():
            raise ValueError("Run release.fetch first: Development takes the build of the server" if development
                             else "Run project.build first")
        clients = {}
        if pair:
            wired = self.plugged(pair)
            if not wired:
                self.emulated(pair)
            clients = dict(clients=[dict(player=1, target=target, device=device, port=port),
                                    dict(player=2, target="usb" if wired else "qemu", device=None if wired else pair,
                                         port=pair if wired else None)])
        options = {} if development else self.local_services(root, service)
        if not development:
            # Without services the console runs the game alone, on any version of the system.
            options.update(local=bool(options or pair and (sdk.metadata(root).get("sessions") or {}).get("relay")), player=self.player)
        return self.start("session.start", **dict(options, target=target, device=device, port=port, package=str(package), **clients,
                          development=project.id if development else None, service=service if development else None,
                          version=sdk.metadata(root).get("version")))

    def local_services(self, root, service):
        """What a Local run answers with: the data of this project's test players, and its server code."""
        meta, options = sdk.metadata(root), {}
        for name in self.services(root):
            configuration(root, name)
            options[name] = str(self.database_path(name))
        if service == "runtime":
            options.update(runtime=str(self.database_path("runtime")), capacity=meta["sessions"]["max_players"])
        if options:
            options.update(player=self.player, version=meta.get("version"))
        return options

    def cloud(self, root, service):
        """The service a Development run proves its access to. A game with matches alone has none."""
        enabled = self.services(root)
        if service is None and len(enabled) == 1:
            service = next(iter(enabled))
        if service not in enabled if enabled else service or not sdk.metadata(root).get("sessions"):
            raise ValueError("Select one declared Development service (database or storage)" if enabled
                             else "This game uses no services of Arclet Network")
        return service

    def emulated(self, device):
        devices.read(device)
        if not tools.ready("emulator"):
            raise ValueError("Install the emulator first")

    def device_list(self):
        return dict(projects.devices(), consoles=devices.listed(), hardware=devices.kinds())

    def created(self, hardware, name=None):
        row = devices.create(hardware, name)
        self.notify(dict(event="devices"))
        return row

    def renamed(self, id, name):
        devices.rename(id, name)
        self.notify(dict(event="devices"))

    def device_account(self, id, account):
        devices.account(id, account)
        self.notify(dict(event="devices"))

    def device_reset(self, id):
        devices.reset(id)
        self.notify(dict(event="devices"))

    def device_removed(self, id):
        devices.remove(id)
        self.notify(dict(event="devices"))

    @staticmethod
    def plugged(port):
        return any(row["port"] == port for row in projects.devices()["ports"])

    def on_board(self, action, port, **params):
        if not self.plugged(port):
            raise ValueError("Choose a detected USB port")
        return self.start("console." + action, port=port, **params)

    def board_install(self, port):
        project = sdk.Project.open(self.project())
        package = project.path / "build" / (project.id + ".arc")
        if not package.is_file():
            raise ValueError("Run project.build first")
        return self.on_board("install", port, package=str(package))

    def install_tool(self, name):
        if name not in tools.TOOLS:
            raise ValueError("Unknown tool")
        return self.start("tools.install", name=name)

    def remove_tool(self, name):
        self.idle()
        tools.remove(name)
        tools.environment()

    def active(self, operation):
        if type(operation) is not int or not self.job or operation != self.job.number:
            raise ValueError("Unknown operation")
        return self.job

    def cancel(self, operation):
        self.active(operation).stop()
        return self.state()

    def input(self, operation, buttons=None, key=None, player=None, touch=None):
        self.active(operation).input(buttons, key, player, touch)

    def play_control(self, operation, action, player=None):
        """Pause every screen of the session, so that two players stop together."""
        job = self.active(operation)
        for one in [player] if player is not None else job.screens or [None]:
            job.live(one).control(action)
        self.notify(dict(event="play", operation=operation, action=action))

    def play_state(self, operation, player=None):
        return self.active(operation).live(player).state()

    def play_change(self, operation, slot, field, value, player=None):
        live = self.active(operation).live(player)
        result = live.change(slot, field, value)
        self.played.add(result)
        self.notify(dict(event="play", operation=operation, action="change", **result))
        return result

    def play_keep(self, changes=None):
        """Carry values changed in the running game to the scene draft, only when asked."""
        editor = self.editing()
        if editor.pending:
            raise ValueError("Recover or discard the autosave before editing")
        ops = self.played.edits(editor.files, changes)
        result = editor.apply(ops)
        if result["applied"]:
            self.played.drop(changes)
        return result

    def performance_read(self, player=None, last=600):
        with self.lock:
            return self.performance.read(player, last)

    def log_list(self):
        with self.lock:
            return list(self.logs)

    def install_sdk(self, version=None):
        pin = sdk.metadata(self.project()).get("sdk") if version is None else version
        if not isinstance(pin, str) or pin not in sdk.RELEASES:
            raise ValueError("This SDK is not in the signed Core release catalog")
        return self.start("sdk.install", pin=pin)

    def remove_sdk(self, version):
        self.idle()
        sdk.remove(version)

    def select(self, version):
        self.idle()
        result = projects.select(self.project(), version)
        self.editor = None
        return result

    def editing(self, write=False):
        from .editor import Editor
        if write:
            self.settled()
        if self.editor is None:
            self.editor = Editor(self.project())
        if write and self.editor.pending:
            raise ValueError("Recover or discard the autosave before editing")
        return self.editor

    def editor_reload(self, discard=False):
        self.idle()
        from .editor import Editor
        editor = Editor(self.project())
        if editor.pending:
            if discard is not True:
                raise ValueError("Confirm discard of autosaved edits")
            if self.editor is not None:
                self.editor.guard()
            editor.discard()
        self.editor = editor
        return editor.state()

    def editor_index(self):
        editor = self.editing()
        return editor.validate(editor.files)

    def preview_scene(self, scene, display="mono", frames=0, language="en"):
        self.local()
        if (display not in ("mono", "color") or language not in ("en", "uk")
                or type(frames) is not int or not 0 <= frames <= 2147483647):
            raise ValueError("Invalid host options")
        return self.start("session.start", target="host", display=display, frames=frames, language=language,
                          preview=(self.editing(True), scene))

    def initialize_scenes(self, confirm=None):
        self.idle()
        return scenes.initialize(self.project(), confirm)

    def enable_space(self):
        """The game may have objects in 3D from now on."""
        root = self.project()
        self.idle()
        meta = json.loads((root / "game.json").read_text(encoding="utf-8"))
        if not space.ready(meta):
            files.write(root, "game.json", json.dumps(space.enable(meta), ensure_ascii=False, indent=2) + "\n")
        return self.features(root)

    def methods(self):
        return {
            "performance.read": self.performance_read,
            "profile.start": self.profiler.start, "profile.list": self.profiler.list,
            "profile.read": self.profiler.read,
            "profile.pause": lambda: self.profiler.control("pause"),
            "profile.resume": lambda: self.profiler.control("resume"),
            "profile.stop": lambda: self.profiler.control("stop"),
            "profile.probe": self.profiler.probe, "profile.export": self.profiler.export,
            "profile.compare": self.profiler.compare,
            "core.info": self.info, "core.state": self.state, "environment.set": self.environment_set,
            "editor.open": lambda: self.current().state(),
            "editor.apply": lambda changes: self.editing(True).apply(changes),
            "editor.undo": lambda: self.step("undo"),
            "editor.redo": lambda: self.step("redo"),
            "editor.save": lambda: self.editing(True).save(),
            "editor.compare": lambda: self.editing().compare(),
            "editor.reload": self.editor_reload,
            "editor.recover": lambda: self.editing().recover(),
            "editor.preview": lambda id: self.editing().preview(id),
            "editor.references": lambda id: self.editor_index().references(id),
            "editor.run": self.preview_scene,
            "scene.initialize": self.initialize_scenes, "scene.space": self.enable_space, "scene.components": components.catalog,
            "script.hints": lambda: hints.collect(self.project(), self.current().files
                                                  if (self.project() / "studio.json").is_file() else None),
            "play.control": self.play_control, "play.state": self.play_state, "play.change": self.play_change,
            "play.changes": lambda: self.played.rows, "play.keep": self.play_keep,
            "scene.references": lambda id: scenes.index(self.project()).references(id),
            "project.open": self.open, "project.validate": lambda: projects.validate(self.project()),
            "project.sync": self.sync, "project.build": lambda: self.start("project.build"),
            "account.state": self.account.state, "account.login": self.account.login,
            "account.cancel": self.account.cancel, "account.logout": self.account.logout,
            "account.projects": self.account.projects,
            "release.status": lambda: self.account.release(self.project()),
            "release.create": lambda: self.account.request(self.project(), "create"),
            "release.compare": lambda: self.account.request(self.project(), "compare"),
            "release.sync": self.sync_listing, "release.link": self.link,
            "release.upload": lambda: self.account.request(self.project(), "upload"),
            "release.rebuild": lambda: self.account.request(self.project(), "rebuild"),
            "release.fetch": self.fetch, "release.queue": self.queue,
            "release.submit": lambda: self.account.request(self.project(), "submit"),
            "settings.read": lambda: settings.read(self.project()), "settings.write": self.write_settings,
            "listing.read": lambda: listing.read(self.project()), "listing.write": self.write_listing,
            "listing.image": self.listing_image, "listing.capture": self.capture,
            "project.bundle": lambda: projects.bundle(self.project()),
            "sdk.install": self.install_sdk, "sdk.catalog": projects.catalog,
            "git.state": lambda: git.state(self.project()), "git.log": lambda **p: git.log(self.project(), **p),
            "git.show": lambda commit: git.show(self.project(), commit),
            "git.compare": lambda path, commit=None, old=None: git.compare(self.project(), path, commit, old),
            "git.branches": lambda: git.branches(self.project()),
            "git.conflict": lambda path: git.conflict(self.project(), path),
            "git.init": lambda: self.version("init"),
            "git.identity": lambda name, email: git.identity(self.project(), name, email),
            "git.remote": lambda url: git.remote(self.project(), url),
            "git.commit": lambda message, paths=None: self.version("commit", message=message, paths=paths),
            "git.discard": lambda paths: self.version("discard", paths=paths),
            "git.restore": lambda path, commit: self.version("restore", path=path, commit=commit),
            "git.switch": lambda name, create=False: self.version("switch", name=name, create=create),
            "git.merge": lambda name: self.version("merge", name=name),
            "git.abort": lambda: self.version("abort"),
            "git.resolve": lambda path, picks: self.version("resolve", path=path, picks=picks),
            "git.fetch": lambda: self.version_online("fetch"), "git.pull": lambda: self.version_online("pull"),
            "git.push": lambda: self.version_online("push"),
            "git.publish": lambda name, owner=None, private=True, description="": self.version_online(
                "publish", name=name, owner=owner, private=private, description=description),
            "git.link": lambda url, join=False: self.version_online("link", url=url, join=join),
            "github.read": self.github,
            "git.clone": lambda url, path: self.start("git.clone", url=url, path=path),
            "project.create": self.create, "project.add": self.add_file,
            "project.files": self.files_listed,
            "file.read": lambda path: files.read(self.project(), path), "file.write": self.write_file,
            "file.move": lambda path, to: self.change_file("move", path, to),
            "file.remove": lambda path: self.change_file("remove", path),
            "file.restore": lambda trash: self.change_file("restore", trash),
            "file.duplicate": lambda path: self.change_file("duplicate", path), "project.search": self.search_files,
            "sdk.docs": lambda name=None: files.docs(self.project(), name),
            "agents.guide": lambda: files.guide(self.project()),
            "agent.listen": self.agents.listen, "agent.answer": self.agents.answer, "agent.connect": self.agents.connect,
            "asset.inspect": lambda path: self.assets().inspect(path),
            "asset.propose": lambda path: self.assets().propose(path),
            "asset.preview": lambda entry, name=None: self.assets().preview(entry, name),
            "asset.listen": lambda name, entry=None, volume=None, pan=0: self.assets().listen(name, entry, volume, pan),
            "asset.apply": lambda entry, name=None: self.assets(True).apply(entry, name),
            "asset.remove": lambda name: self.assets(True).remove(name),
            "asset.reimport": lambda path: self.assets(True).reimport(path),
            "scene.layout": lambda id: files.layout(self.current().files, id, self.project()), "tools.check": projects.tools,
            "cache.clear": lambda: objects.clear(object_cache()), "tools.install": self.install_tool, "tools.remove": self.remove_tool,
            "sdk.list": lambda: sorted(p.parent.name for p in (sdk.home() / "sdks").glob("*/sdk.json")),
            "sdk.select": self.select, "sdk.remove": self.remove_sdk, "devices.list": self.device_list,
            "devices.create": self.created, "devices.rename": self.renamed, "devices.account": self.device_account,
            "console.games": lambda port: self.on_board("games", port),
            "console.install": self.board_install,
            "console.remove": lambda port, id: self.on_board("remove", port, id=id),
            "devices.reset": self.device_reset, "devices.remove": self.device_removed,
            "session.start": self.launch, "session.input": self.input, "session.stop": self.cancel,
            "operation.cancel": self.cancel, "player.add": self.add, "player.select": self.choose,
            "inspector.subscribe": self.inspector.subscribe, "inspector.list": self.inspector.records,
            "inspector.export": self.inspector.export,
            "services.read": lambda service=None: services.read(self, service),
            "achievements.list": lambda: self.achievement_state("list"),
            "achievements.connection": lambda online: self.achievement_state("connection", online),
            "achievements.sync": lambda: self.achievement_state("sync"),
            "database.request": self.database_request, "storage.request": self.storage_request,
            "data.reset": self.reset, "players.reset": self.reset_players, "logs.list": self.log_list,
        }

    def info(self):
        return dict(version=version("arclet-studio-core"), protocol="1.0", methods=sorted(self.methods()), sync=bool(projects.provider()),
                    localRuntime=True, developmentLaunch=True, developmentTargets=["usb", "qemu"], usb=projects.devices()["usb"], media="mmap-v2",
                    byteOrder=sys.byteorder, audioRate=22050)
