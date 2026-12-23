"""Agents in the open project: what they may call, who confirms, and how they reach a window.

An editor window owns the Core of its game. While it listens, an MCP server on the same
computer (see mcp.py) joins that Core instead of starting another, so both work on one draft.
"""
import functools
import hashlib
import inspect
import json
import os
from pathlib import Path
import secrets
import shlex
import socket
import subprocess
import sys
import threading

import arclet_sdk as sdk

READ, WRITE = "read", "write"
ANSWER = 120  # seconds a person has to confirm


def outside(params, core):
    source = params.get("source")
    return isinstance(source, str) and not Path(source).resolve().is_relative_to(core.project())


# Every method of Core is in one of these two tables; tests/test_mcp.py checks it. A function
# instead of READ or WRITE tells which calls a person confirms in the window first.
ALWAYS = lambda params, core: True
POLICY = {
    "environment.set": lambda params, core: params.get("name") != "Local",
    "services.read": READ,
    "core.info": READ, "core.state": READ, "tools.check": READ, "cache.clear": WRITE,
    "project.files": READ, "project.validate": READ, "project.build": READ, "project.bundle": READ,
    "project.add": outside, "file.read": READ, "file.write": WRITE,
    "file.move": WRITE, "file.remove": ALWAYS,
    "file.restore": WRITE, "file.duplicate": WRITE, "project.search": READ,
    "editor.open": READ, "editor.apply": WRITE, "editor.undo": WRITE, "editor.redo": WRITE,
    "editor.save": WRITE, "editor.compare": READ, "editor.recover": WRITE,
    "editor.reload": lambda params, core: params.get("discard") is True,
    "editor.references": READ, "editor.trace": READ, "editor.run": READ, "scene.layout": READ,
    "scene.initialize": WRITE, "scene.space": WRITE, "scene.components": READ, "script.hints": READ,
    "play.control": READ, "play.state": READ, "play.change": READ, "play.changes": READ, "play.keep": WRITE,
    "asset.inspect": READ, "asset.propose": READ, "asset.preview": READ, "asset.listen": READ, "asset.apply": WRITE,
    "asset.remove": ALWAYS, "asset.reimport": WRITE,
    "session.start": lambda params, core: params.get("target") == "usb" or core.plugged(params.get("pair")),
    "session.input": READ, "session.stop": READ, "logs.list": READ,
    "devices.list": READ, "devices.create": WRITE, "devices.rename": WRITE, "devices.account": WRITE,
    "console.games": READ, "console.install": ALWAYS, "console.remove": ALWAYS,
    "devices.reset": ALWAYS, "devices.remove": ALWAYS, "tools.install": ALWAYS, "tools.remove": ALWAYS,
    "player.add": WRITE, "player.select": WRITE, "data.reset": ALWAYS, "players.reset": ALWAYS,
    "inspector.list": READ, "database.request": READ, "storage.request": READ,
    "achievements.list": READ, "achievements.connection": READ, "achievements.sync": READ,
    "performance.read": READ,
    "profile.start": READ, "profile.list": READ, "profile.read": READ, "profile.pause": READ, "profile.resume": READ,
    "profile.stop": READ, "profile.compare": READ,
    "git.state": READ, "git.log": READ, "git.show": READ, "git.compare": READ, "git.branches": READ,
    "git.conflict": READ, "git.fetch": WRITE, "git.init": ALWAYS, "git.commit": ALWAYS, "git.discard": ALWAYS,
    "git.restore": ALWAYS, "git.switch": ALWAYS, "git.merge": ALWAYS, "git.abort": ALWAYS, "git.resolve": ALWAYS,
    "git.pull": ALWAYS, "git.push": ALWAYS, "git.publish": ALWAYS, "git.link": ALWAYS,
    "sdk.catalog": READ, "sdk.install": WRITE, "sdk.select": WRITE, "sdk.remove": ALWAYS, "sdk.docs": READ,
    "account.state": READ, "release.status": READ, "release.fetch": READ, "release.compare": READ,
    "release.create": ALWAYS, "release.link": ALWAYS, "release.sync": ALWAYS, "release.upload": ALWAYS,
    "release.rebuild": ALWAYS, "release.submit": ALWAYS,
    "listing.read": READ, "listing.write": WRITE, "listing.image": outside, "listing.capture": WRITE,
}
PRIVATE = {
    "project.open": "the agent works in the project chosen for it",
    "project.create": "the agent works in the project chosen for it",
    "project.sync": "changes the project on the server",
    "account.projects": "the agent works in the project chosen for it",
    "account.login": "signing in belongs to the person",
    "account.cancel": "signing in belongs to the person",
    "account.logout": "signing in belongs to the person",
    "profile.probe": "only for Development captures",
    "profile.export": "profile.read has the same data",
    "inspector.subscribe": "changes what the window receives; inspector.list has the same data",
    "inspector.export": "inspector.list has the same data",
    "scene.references": "editor.references includes unsaved edits",
    "scene.trace": "editor.trace includes unsaved edits",
    "editor.preview": "asset.preview shows any asset",
    "operation.cancel": "the same as session.stop",
    "sdk.list": "sdk.catalog has the same data",
    "agents.guide": "the person adds it in the window",
    "agent.listen": "belongs to the window", "agent.answer": "belongs to the window",
    "agent.connect": "belongs to the window",
    "git.identity": "the person says who they are",
    "git.remote": "git.link does this and checks what is there",
    "github.read": "lists every repository of the person; git.publish and git.link need only a name or an address",
    "git.clone": "the agent works in the project chosen for it",
}
EVENTS = {"running", "finished", "failed", "cancelled", "log", "profile", "release"}


class Refused(ValueError):
    pass


def folder():
    return sdk.home() / "studio" / "agents"


def record(root):
    name = str(root).lower() if os.name == "nt" else str(root)
    return folder() / (hashlib.sha256(name.encode()).hexdigest()[:32] + ".json")


def private(path, data):
    """A file only this person can read, complete from the start."""
    path.parent.mkdir(parents=True, exist_ok=True)
    temp = path.with_name(f".{path.name}.{secrets.token_hex(4)}")
    with open(os.open(temp, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600), "w", encoding="utf-8") as out:
        out.write(data if isinstance(data, str) else json.dumps(data))
    temp.replace(path)


def allowed(core, ask=None):
    """Core's methods as an agent sees them. `ask` puts a question to the person."""
    def guard(name, method, rule):
        signature = inspect.signature(method)

        @functools.wraps(method)
        def call(*args, **kwargs):
            # By name, however they were sent: the rule must not miss one.
            params = signature.bind(*args, **kwargs).arguments
            if callable(rule) and rule(params, core):
                if ask is None:
                    raise Refused("A person has to confirm this. Open the game in Arclet Studio and try again")
                ask(name, params)
            with core.gate:
                result = method(*args, **kwargs)
            if rule != READ and name != "session.start":  # a session reports itself
                core.notify(dict(event="changed", method=name))
            return result
        return call
    methods = core.methods()
    return {name: guard(name, methods[name], rule) for name, rule in POLICY.items()}


class Client:
    def __init__(self, sock, name):
        self.sock, self.name = sock, name
        self.lock = threading.Lock()

    def send(self, message):
        with self.lock:
            self.sock.sendall(json.dumps(message, allow_nan=False).encode() + b"\n")

    def close(self):
        try:
            self.sock.shutdown(socket.SHUT_RDWR)
        except OSError:
            pass  # already gone


class Agents:
    """The window's side: a loopback port whose address and key only this person can read."""

    def __init__(self, core):
        self.core = core
        self.clients = []
        self.enabled = False
        self.server = self.path = None
        self.questions = {}
        self.number = 0
        self.lock = threading.Lock()

    def state(self):
        return dict(enabled=self.enabled, agents=[c.name for c in self.clients])

    def report(self):
        self.core.notify(dict(event="agent", **self.state()))

    def listen(self, enabled=True):
        """Let agents into the open project, or send them away until allowed again."""
        if type(enabled) is not bool:
            raise ValueError("Expected boolean enabled")
        root = self.core.project()
        self.enabled = enabled
        if self.server is None:
            self.key = secrets.token_hex(32)
            self.server = socket.create_server(("127.0.0.1", 0))
            threading.Thread(target=self.accept, args=(self.server,), daemon=True).start()
        if self.path != record(root):
            self.forget()
            private(record(root), dict(port=self.server.getsockname()[1], key=self.key, path=str(root)))
            self.path = record(root)
        if not enabled:
            for client in list(self.clients):
                client.close()
            for question in list(self.questions.values()):
                question["done"].set()
        return self.state()

    def accept(self, server):
        while True:
            try:
                sock, _ = server.accept()
            except OSError:
                return
            threading.Thread(target=self.serve, args=(sock,), daemon=True).start()

    def serve(self, sock):
        from .rpc import handle
        client = None
        try:
            with sock:
                sock.settimeout(5)
                stream = sock.makefile("rb")
                hello = json.loads(stream.readline(4096))
                if not secrets.compare_digest(str(hello.get("key")).encode(), self.key.encode()):
                    return
                client = Client(sock, " ".join(str(hello.get("name") or "MCP").split())[:60])
                with self.lock:
                    entered = self.enabled
                    if entered:
                        self.clients.append(client)
                client.send(dict(entered=entered))
                if not entered:
                    return
                sock.settimeout(None)
                self.report()
                methods = allowed(self.core, functools.partial(self.ask, client))
                for line in stream:
                    reply = handle(methods, line)
                    if reply is not None:
                        client.send(reply)
        except (OSError, ValueError, AttributeError):
            pass  # not one of ours, or it left
        finally:
            if client in self.clients:
                self.clients.remove(client)
                self.report()

    def event(self, data):
        if data.get("event") in EVENTS:
            for client in list(self.clients):
                try:
                    client.send(dict(jsonrpc="2.0", method="studio.event", params=data))
                except OSError:
                    pass  # its own thread notices

    def ask(self, client, method, params):
        with self.lock:
            self.number += 1
            number = self.number
            question = self.questions[number] = dict(done=threading.Event(), allow=False)
        self.core.notify(dict(event="confirm", question=number, agent=client.name, method=method,
                              params={k: v for k, v in params.items() if isinstance(v, (str, int, bool))
                                      or isinstance(v, list) and all(isinstance(i, str) for i in v)}))
        answered = question["done"].wait(ANSWER)
        del self.questions[number]
        if not question["allow"]:
            if not answered:
                self.core.notify(dict(event="confirm", question=number, expired=True))
            raise Refused("The person refused this in Arclet Studio" if answered else
                          "Nobody confirmed this in Arclet Studio in time")

    def answer(self, question, allow):
        found = self.questions.get(question)
        if found is None or type(allow) is not bool:
            raise ValueError("Unknown question")
        found["allow"] = allow
        found["done"].set()

    def forget(self):
        if self.path is not None:
            self.path.unlink(missing_ok=True)
            self.path = None

    def close(self):
        self.enabled = False
        self.forget()
        if self.server is not None:
            self.server.close()
        for client in list(self.clients):
            client.close()

    def connect(self, python=None):
        """How MCP clients start the server for this project. `python` is an interpreter that
        outlives updates of Core; a small launcher then finds the Core in use."""
        if python is not None and not isinstance(python, str):
            raise ValueError("Expected an interpreter path")
        root = str(self.core.project()) if self.core.root or python is None else None
        if python is None:
            command = [sys.executable, "-m", "arclet_studio", "mcp", root]
        else:
            home = sdk.home() / "studio"
            private(home / "mcp.json", dict(python=sys.executable, tools=os.environ.get("ARCLET_STUDIO_TOOLS"),
                                            home=str(sdk.home())))
            private(home / "mcp.py", LAUNCHER)
            if root is None:  # a manager only keeps the launcher on the Core in use
                return {}
            command = [python, "-I", str(home / "mcp.py"), root]
        quoted = subprocess.list2cmdline(command) if os.name == "nt" else shlex.join(command)
        return dict(folder=root, command=quoted,
                    config=json.dumps(dict(mcpServers=dict(arclet=dict(command=command[0], args=command[1:]))),
                                      indent=2, ensure_ascii=False))


LAUNCHER = '''"""Starts the MCP server of the Arclet Studio Core in use. Written by Arclet Studio."""
import json
import os
from pathlib import Path
import subprocess
import sys

core = json.loads(Path(__file__).with_name("mcp.json").read_text(encoding="utf-8"))
env = dict(os.environ, ARCLET_HOME=core["home"])
if core.get("tools"):
    env["PATH"] = core["tools"] + os.pathsep + env.get("PATH", "")
command = [core["python"], "-X", "utf8", "-IB", "-m", "arclet_studio", "mcp", *sys.argv[1:]]
if not os.path.exists(command[0]):
    sys.exit("Open Arclet Studio once: its Core has moved")
if os.name == "nt":
    sys.exit(subprocess.call(command, env=env))
os.execve(command[0], command, env)
'''
