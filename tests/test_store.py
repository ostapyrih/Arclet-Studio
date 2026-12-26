"""The Store page and the game on the server: the real CLI against a loopback Developer API."""
import hashlib
from http.server import BaseHTTPRequestHandler, HTTPServer
import json
from pathlib import Path
import queue
import tempfile
import threading
import unittest
from unittest.mock import patch

from arclet_cli import developer_cli
from arclet_studio import agent, listing, mcp
from arclet_studio.account import server_key
from arclet_studio.core import Core
from arclet_studio.picture import png

TOKEN = "a" * 64


def signed(source):
    """A build as the server leaves it: signed with a key made from the digest of the sources."""
    return b"\xffserver build" + b"ARSG" + bytes.fromhex(server_key(source)[:8]) + bytes(64)


def shot(level):
    return png(2, 2, bytes([level]) * 12, 1)


class API(BaseHTTPRequestHandler):
    def reply(self, code, body):
        data = json.dumps(body).encode() if isinstance(body, dict) else body if isinstance(body, bytes) else body.encode()
        self.send_response(code)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def project(self):
        s = self.server
        return dict(nick="Dev", project=dict(
            game="demo", title="", title_en="Demo", owned=True,
            uploads=[dict(version=0x10203, source_digest=s.source)] if s.source else [],
            submissions=[dict(listing_only=False, status="changes", sha512=s.source, comment="Add a cover")] if s.submitted else []))

    def release(self):
        build = signed(self.server.source)
        return dict(game="demo", version=0x10203, source_digest=self.server.source, targets=[
            dict(target="esp32", status="built", attempt=1, bytes=len(build), sha512=hashlib.sha512(build).hexdigest(), compiler="gcc"),
            dict(target="esp32s3", status="failed", attempt=1, error="main.cpp:1: no")])

    def handle_request(self, body):
        s, path = self.server, self.path.removeprefix("/api/v1/developer/")
        if self.headers["Authorization"] != "Bearer " + TOKEN:
            return self.reply(401, "sign in with arclet login")
        s.calls.append((self.command, path))
        if path == "projects":
            if self.command == "POST":
                s.created = json.loads(body)
                return self.reply(201, self.project())
            return self.reply(200, dict(nick="Dev", projects=[dict(game="demo", title="Demo", owned=True,
                                                                   review_kind=None, review_status=None)],
                                        consoles=[dict(number=7, name="Mono", online=True, allowed=False)]))
        if not s.created:
            return self.reply(404, "404 page not found")
        if path == "projects/demo":
            return self.reply(200, self.project())
        if path == "services/demo":
            sent = json.loads(body)
            if "revision" in sent:
                s.page.update(sent.get("listing", {}))
                s.manifest = sent.get("manifest", s.manifest)
            return self.reply(200, dict(manifest=s.manifest, services={}, revision=0, listing=s.page))
        if path.startswith("assets/demo/"):
            return self.reply(200, developer_image(body))
        if path.startswith("builds/demo/"):
            return self.reply(200, s.build or signed(s.source))
        if self.command == "GET" and not s.source:
            return self.reply(404, "404 page not found")
        if path == "matchmaking/demo":
            s.queue = json.loads(body)
            return self.reply(200, {})
        if path == "releases/demo":
            digest = hashlib.sha512(body).hexdigest()
            if s.source not in (None, digest):
                return self.reply(409, "This version already has other sources. Raise the version in game.json.")
            s.source = digest
            return self.reply(201, self.release())
        if path.endswith("/submit"):
            s.submitted = True
        return self.reply(200, self.release())

    def do_GET(self):
        self.handle_request(b"")

    def do_POST(self):
        self.handle_request(self.rfile.read(int(self.headers.get("Content-Length", 0))))

    def log_message(self, *_):
        pass


def developer_image(body):
    from arclet_cli.project_sync import image_key
    return image_key(body)


class StoreTest(unittest.TestCase):
    def setUp(self):
        self.server = HTTPServer(("127.0.0.1", 0), API)
        self.server.calls, self.server.created, self.server.source = [], None, None
        self.server.submitted, self.server.manifest, self.server.build = False, {}, None
        self.server.page = dict(name={}, description={}, assets={}, genre=None)
        threading.Thread(target=self.server.serve_forever, daemon=True).start()
        self.addCleanup(self.server.server_close)
        self.addCleanup(self.server.shutdown)
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = Path(folder.name) / "demo"
        self.root.mkdir()
        (self.root / "main.cpp").write_text("int x;\n")
        (self.root / "game.json").write_text(json.dumps(dict(
            id="demo", name={"en": "Demo", "uk": "Демо"}, version="1.2.3", sdk="0.2.11", type="native", keep="me")), encoding="utf-8")
        self.token = TOKEN
        store = type("Store", (), dict(read=lambda _: self.token))()
        base = f"http://127.0.0.1:{self.server.server_port}"
        for mock in (patch.object(developer_cli, "DEFAULT_NETWORK", base),
                     patch.object(developer_cli, "CredentialStore", lambda _: store),
                     patch("arclet_studio.projects.validate"), patch("arclet_sdk.bundle.published", return_value=True),
                     patch("arclet_sdk.bundle._payload_digest", return_value="0" * 64),
                     patch("pathlib.Path.home", return_value=Path(folder.name))):
            mock.start()
            self.addCleanup(mock.stop)
        self.events = queue.Queue()
        self.core = Core(self.events.put)
        self.addCleanup(self.core.close)
        self.core.root = self.root

    def ask(self, method, **params):
        self.assertEqual(self.core.methods()[method](**params), {})
        event = self.events.get(timeout=10)
        self.core.account.reading.acquire()  # the answer is out before the next request may start
        self.core.account.reading.release()
        self.assertNotIn(TOKEN, json.dumps(event))
        return event

    def test_from_a_new_game_to_a_review(self):
        state = self.ask("release.status")
        self.assertIsNone(state["project"])
        self.assertNotIn("reason", state)
        self.assertIn("404", self.ask("release.upload")["reason"])
        state = self.ask("release.create")
        self.assertEqual((state["done"], state["nick"], state["project"]["title"]), (True, "Dev", "Demo"))
        self.assertEqual(self.server.created["name"], {"en": "Demo", "uk": "Демо"})
        event = self.ask("account.projects")
        self.assertEqual(event["projects"], [dict(game="demo", title="Demo", owned=True)])
        self.assertEqual(event["consoles"], [dict(number=7, name="Mono", online=True, allowed=False)])

        for level in (1, 2):
            file = self.root.parent / f"{level}.png"
            file.write_bytes(shot(level))
            page = self.core.methods()["listing.image"]("screenshot", str(file))
        self.assertEqual(page["screenshots"], ["store/screenshot1.png", "store/screenshot2.png"])
        self.assertEqual(page["missing"], ["genre", "icon"])
        listing.write(self.root, dict(genre="puzzle", description={"uk": "Сад"}))
        state = self.ask("release.sync")
        self.assertTrue(state.get("done"), state)
        self.assertEqual(self.server.manifest["genre"], "puzzle")
        self.assertEqual(sorted(self.server.page["assets"]), ["screen1", "screen2"])
        self.assertEqual(self.server.page["description"], {"uk": "Сад"})

        state = self.ask("release.upload")
        build = signed(self.server.source)
        self.assertEqual(state["targets"], [dict(target="esp32", status="built", bytes=len(build),
                                                 sha512=hashlib.sha512(build).hexdigest()),
                                            dict(target="esp32s3", status="failed", error="main.cpp:1: no")])
        self.assertFalse(state["changed"])
        (self.root / "main.cpp").write_text("int y;\n")
        state = self.ask("release.upload")
        self.assertIn("Raise the version", state["reason"])
        self.assertTrue(state["changed"])
        state = self.ask("release.submit")
        self.assertEqual(state["project"]["reviews"],
                         [dict(kind="build", status="changes", version="1.2.3", comment="Add a cover")])

    def test_link_and_compare(self):
        self.server.created = {"game": "demo"}
        self.server.page["name"] = {"en": "Website"}
        self.server.manifest = {"genre": "puzzle"}
        (self.root / "game.json").write_text(json.dumps(dict(
            id="other", name={"en": "Demo"}, version="1.2.3", sdk="0.2.11", type="native")), encoding="utf-8")
        state = self.ask("release.link", game="demo")
        self.assertEqual((state["done"], state["game"], state["project"]["title"]), (True, "demo", "Demo"))
        self.assertEqual(json.loads((self.root / "game.json").read_text(encoding="utf-8"))["id"], "demo")
        before = (self.root / "game.json").read_bytes()
        rows = {r["field"]: r for r in self.ask("release.compare")["differences"]}
        self.assertEqual(rows["text.name.en"], dict(field="text.name.en", change="conflict", local="Demo", remote="Website"))
        self.assertEqual((rows["manifest.genre"]["change"], rows["manifest.version"]["change"]), ("take", "send"))
        self.assertEqual((self.root / "game.json").read_bytes(), before)
        self.assertIn("conflict on text.name.en", self.ask("release.sync", prefer={"manifest.genre": "local"})["reason"])
        self.assertTrue(self.ask("release.sync", prefer={"text.name.en": "local"})["done"])
        self.assertEqual((self.server.page["name"], self.server.manifest["genre"]), ({"en": "Demo"}, "puzzle"))
        self.assertEqual(self.ask("release.compare")["differences"], [])
        with self.assertRaises(ValueError):
            self.core.methods()["release.sync"](prefer={"text.name.en": "both"})

    def test_an_agent_takes_the_same_steps(self):
        session = mcp.Session(self.root)
        self.addCleanup(session.close)
        with patch.object(agent, "allowed", lambda core: core.methods()):  # the person allows everything
            def use(name, **options):
                session.connect()
                session.uses = mcp.TOOLS[name].uses
                return mcp.TOOLS[name](session, **options)
            self.assertIsNone(use("server_release")["project"])
            page = use("store_page", values=dict(genre="puzzle"))
            self.assertEqual(page["genre"], "puzzle")
            for action in ("create", "sync", "upload"):
                state = use("server_release", action=action)
            self.assertEqual(len(state["targets"]), 2)
            self.token = None
            with self.assertRaisesRegex(mcp.Failure, "Settings, Account"):
                use("server_release", action="submit")
        self.assertFalse(self.server.submitted)

    def test_an_agent_without_a_window_sends_nothing(self):
        session = mcp.Session(self.root)
        self.addCleanup(session.close)
        session.connect()
        session.uses = mcp.TOOLS["server_release"].uses
        with self.assertRaises(mcp.Failure):
            mcp.TOOLS["server_release"](session, action="create")
        self.assertIsNone(self.server.created)

    def test_signed_out(self):
        self.token = "b" * 64
        self.assertTrue(self.ask("release.status")["signedOut"])
        self.assertTrue(self.ask("account.projects")["signedOut"])
        self.token = None
        self.assertIn("Sign in", self.ask("release.create")["reason"])
        self.assertEqual(self.server.calls, [])

    def test_page_changes_only_its_fields(self):
        listing.write(self.root, dict(name={"uk": ""}, cover=None))
        meta = json.loads((self.root / "game.json").read_text(encoding="utf-8"))
        self.assertEqual((meta["name"], meta["keep"], meta["sdk"]), ({"en": "Demo"}, "me", "0.2.11"))
        before = (self.root / "game.json").read_bytes()
        for values in ({}, {"sdk": "9"}, {"genre": "best"}, {"name": {"en": "x" * 32}}, {"name": {"fr": "x"}},
                       {"icon": "../x.png"}, {"icon": "missing.png"}, {"screenshots": ["main.cpp"] * 7}):
            with self.assertRaises(ValueError, msg=str(values)):
                listing.write(self.root, values)
        with self.assertRaises(ValueError):
            listing.add(self.root, "icon", b"GIF89a")
        self.assertEqual((self.root / "game.json").read_bytes(), before)
        for level in (1, 2):
            page = listing.add(self.root, "icon", shot(level))
        self.assertEqual(page["icon"], "store/icon.png")
        self.assertEqual((self.root / "store/icon.png").read_bytes(), shot(2))

    def test_development_runs_the_exact_build_of_the_server(self):
        from arclet_studio import run
        package = self.root / "build/demo.development.arc"
        self.ask("release.create")
        self.assertIn("Upload version 1.2.3", self.ask("release.fetch")["reason"])
        self.ask("release.upload")
        self.server.build = signed(self.server.source)[:-1] + b"?"
        self.assertIn("damaged", self.ask("release.fetch")["reason"])
        self.assertFalse(package.exists())
        self.server.build = None
        self.assertTrue(self.ask("release.fetch")["done"])
        self.assertEqual(package.read_bytes(), signed(self.server.source))
        # The console gets the key of the server's build, not the one of this developer.
        key = server_key(self.server.source)
        self.assertEqual(run.signer(package.read_bytes(), package), b" " + key.encode())
        self.core.environment_set("Development")
        with patch("arclet_studio.core.projects.devices", return_value=dict(ports=[dict(port="mono", name="Mono")])), \
                patch("arclet_studio.core.sdk.Project.open") as project, patch.object(self.core, "start") as start, \
                patch.object(self.core, "services", return_value={"database"}):
            project.return_value.id = "demo"
            self.core.launch("usb", port="mono")
            self.assertEqual(start.call_args.kwargs["package"], str(package))
            package.unlink()
            with self.assertRaisesRegex(ValueError, "release.fetch"):
                self.core.launch("usb", port="mono")

    def test_matchmaking_of_the_uploaded_build(self):
        self.ask("release.create")
        self.assertIn("Upload version 1.2.3", self.ask("release.queue", enabled=True)["reason"])
        self.ask("release.upload")
        for enabled in (True, False):
            state = self.ask("release.queue", enabled=enabled)
            self.assertEqual((state["done"], state["queue"]), (True, enabled))
            self.assertEqual(self.server.queue, dict(version=0x10203, buildSHA512=self.server.source,
                                                     enabled=enabled, environment="development"))
        with self.assertRaises(ValueError):
            self.core.methods()["release.queue"](enabled="yes")

    def test_a_terminal_runs_development_like_the_window(self):
        from arclet_studio import run
        self.server.created = {"game": "demo"}
        started = []

        def start(core, method, **params):
            started.append(params)
            core.notify(dict(event="running"))
            core.notify(dict(event="finished", exitCode=0))
        with patch("arclet_studio.core.projects.devices", return_value=dict(ports=[dict(port="mono", name="Mono")])), \
                patch("arclet_studio.core.sdk.Project.open") as project, patch.object(Core, "start", start), \
                patch("arclet_studio.core.projects.describe", return_value={}), \
                patch.object(Core, "features", return_value={}), \
                patch.object(Core, "services", return_value={"database"}):
            project.return_value.id = "demo"
            with self.assertRaisesRegex(ValueError, "Upload version 1.2.3"):
                run.development(self.root, "mono")
            self.server.source = "0" * 128
            self.assertEqual(run.development(self.root, "mono"), 0)
        self.assertEqual((started[0]["development"], started[0]["service"], started[0]["package"]),
                         ("demo", "database", str(self.root.resolve() / "build/demo.development.arc")))


if __name__ == "__main__":
    unittest.main()
