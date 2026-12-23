"""Arclet ID, the open game on the server and its builds, through Arclet CLI.

The network answers in its own time, so each request runs in a thread and reports
with an `account`, `projects` or `release` event. The credential stays in the system's store and
never enters the protocol.
"""
import contextlib
import hashlib
import json
import sys
import threading
from urllib.error import HTTPError, URLError

import arclet_sdk as sdk


CHIPS = dict(usb="esp32", qemu="esp32s3")  # Breadboard Mono by USB; every virtual console


def cli():
    try:
        from arclet_cli import developer_cli, projects  # noqa: F401 - both or none
    except ImportError as exc:
        raise ValueError("Install the current Arclet CLI to use Arclet ID") from exc
    return developer_cli


def reason(exc):
    if isinstance(exc, HTTPError):
        with exc:
            text = exc.read(256).decode("utf-8", "replace").strip()
        return f"HTTP {exc.code}: {text}" if text else f"HTTP {exc.code}"
    if isinstance(exc, (URLError, TimeoutError)):
        return "Arclet Network does not answer. Check the connection and try again"
    return str(exc) or type(exc).__name__


def server_key(digest):
    """The public key inside a build of the server. The server derives the key from the digest of
    the sources, so equal sources give equal bytes, and no console trusts it by itself: a console
    takes it from Studio for one run, as it takes the key of a local build."""
    from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey
    seed = hashlib.sha256(b"arclet source build\0" + bytes.fromhex(digest)).digest()
    return Ed25519PrivateKey.from_private_bytes(seed).public_key().public_bytes_raw().hex()


class Account:
    def __init__(self, notify):
        self.notify = notify
        self.waiting = None  # set to give up the sign-in in progress
        self.reading = threading.Lock()
        self.held = None  # the last answer about a version on the server

    def store(self):
        module = cli()
        base = module.origin(module.DEFAULT_NETWORK)
        return module, base, module.CredentialStore(base)

    def state(self):
        try:
            return dict(signedIn=bool(self.store()[2].read()), waiting=self.waiting is not None)
        except (OSError, ValueError) as exc:
            return dict(signedIn=False, waiting=False, unavailable=str(exc))

    @staticmethod
    def background(work, *args):
        threading.Thread(target=work, args=args, daemon=True).start()

    def login(self):
        module, base, store = self.store()
        if self.waiting is None:
            self.waiting = threading.Event()
            self.background(self._login, module, base, store, self.waiting)
        return {}

    def _login(self, module, base, store, stop):
        def show(url, code):
            self.notify(dict(event="account", signedIn=False, waiting=True, url=url, code=code))

        def pause(seconds):
            if stop.wait(seconds):
                raise InterruptedError
        try:
            result = dict(signedIn=True, account=module.login(base, store, show, pause))
        except InterruptedError:
            result = dict(signedIn=False)
        except (OSError, KeyError, ValueError) as exc:
            result = dict(signedIn=False, reason=reason(exc))
        self.waiting = None
        self.notify(dict(event="account", waiting=False, **result))

    def cancel(self):
        if self.waiting:
            self.waiting.set()
        return {}

    def logout(self):
        self.background(self._logout, *self.store())
        return {}

    def _logout(self, module, base, store):
        try:
            module.logout(base, store)
            self.notify(dict(event="account", signedIn=False, waiting=False))
        except (OSError, ValueError) as exc:
            self.notify(dict(event="account", signedIn=True, waiting=False, reason=reason(exc)))

    def projects(self):
        """The nick and the projects of the account, with a `projects` event."""
        self.background(self._projects, *self.store())
        return {}

    def _projects(self, module, base, store):
        from arclet_cli import projects
        result = dict(event="projects", page=f"{base}/developer/")
        try:
            data = projects.fetch(base, self.token(store))
            result.update(nick=data["nick"], projects=[
                {k: row[k] for k in ("game", "title", "owned", "review_kind", "review_status") if row.get(k) is not None}
                for row in data["projects"]], consoles=[
                {k: row[k] for k in ("number", "name", "online", "allowed")} for row in data["consoles"]])
        except (OSError, KeyError, TypeError, ValueError) as exc:
            result.update(reason=reason(exc), signedOut=isinstance(exc, HTTPError) and exc.code == 401)
        self.notify(result)

    def reset_players(self):
        """Erases what Player 1 and 2 saved on the server, with a `players` event."""
        self.background(self._reset_players)
        return {}

    def _reset_players(self):
        from . import players
        try:
            players.reset()
            self.notify(dict(event="players", done=True))
        except (OSError, ValueError) as exc:
            self.notify(dict(event="players", reason=reason(exc)))

    @staticmethod
    def token(store):
        token = store.read()
        if not token:
            raise ValueError("Sign in to Arclet ID")
        return token

    def release(self, root):
        """The project on the server and the targets of this version. One request at a time."""
        return self.request(root)

    def request(self, root, work=None, **options):
        """Do `work` on the server first, then report what the server holds."""
        meta = sdk.metadata(root)
        game, version = sdk.game_id(meta.get("id")), str(meta.get("version"))
        module, base, store = self.store()
        if not self.reading.acquire(blocking=False):
            if work is None:
                return {}
            raise ValueError("Arclet Network is still answering. Try again in a moment")
        try:
            self.background(self._release, root, game, version, module, base, store, work, options)
        except RuntimeError:
            self.reading.release()
            raise
        return {}

    def _release(self, root, game, version, module, base, store, work, options):
        result = dict(event="release", path=str(root), game=game, version=version,
                      page=f"{base}/developer/games/{game}/?view=builds")
        if work:
            result["action"] = work
        try:
            token = self.token(store)
            if work:
                try:
                    more = getattr(self, "_" + work)(root, game, version, module, base, token, **options)
                    result.update(more or {}, done=True)
                    if work == "link":
                        game = result["game"] = options["to"]
                        result["page"] = f"{base}/developer/games/{game}/?view=builds"
                except (OSError, KeyError, TypeError, ValueError) as exc:
                    result["reason"] = reason(exc)
            self.look(result, module, base, token)
            if result.get("targets"):
                result["changed"] = self.digest(root) != result["source"]
        except (OSError, KeyError, TypeError, ValueError) as exc:
            result.setdefault("reason", reason(exc))
            if isinstance(exc, HTTPError) and exc.code == 401:
                result["signedOut"] = True
        finally:
            self.reading.release()
        self.held = result
        self.notify(result)

    def released(self, root):
        """Where and as what the server holds this version, after `release.status`."""
        meta, held = sdk.metadata(root), self.held or {}
        if (held.get("path"), held.get("version")) != (str(root), str(meta.get("version"))) or not held.get("source"):
            raise ValueError("Upload this version to the server first, or read release.status again")
        return self.store()[1], held["source"]

    @staticmethod
    def look(result, module, base, token):
        """What the server holds; without `project` this account has none for the game."""
        from arclet_cli import projects
        game, version = result["game"], result["version"]
        try:
            data = projects.fetch(base, token, game)
        except HTTPError as exc:
            if exc.code != 404:
                raise
            exc.close()
            result.update(project=None, targets=[])
            return
        row = data["project"]
        versions = {upload["source_digest"]: projects.version(upload["version"]) for upload in row["uploads"]}
        reviews = [dict(kind="listing" if s["listing_only"] else "build", status=s["status"],
                        **({"version": versions[s["sha512"]]} if s.get("sha512") in versions else {}),
                        **({"comment": s["comment"]} if s.get("comment") else {})) for s in row["submissions"]]
        published = next((s.get("version") for s in reviews if s["kind"] == "build" and s["status"] == "published"), None)
        result.update(nick=data["nick"], project=dict(
            title=row.get("title_en") or row["title"], owned=row["owned"], published=published, reviews=reviews[:5],
            versions=list(versions.values())), targets=[])
        if version not in versions.values() or not row["owned"]:
            return  # this version was never uploaded
        with module.get(base, f"/api/v1/developer/releases/{game}/{version}", Authorization="Bearer " + token) as response:
            release = json.loads(response.read(1 << 20))
        result["source"] = release["source_digest"]
        result["targets"] = [{k: t[k] for k in ("target", "status", "waited", "bytes", "sha512", "error") if k in t}
                             for t in release["targets"]]

    # What a person starts from the Store page. Approval stays with a reviewer on the website.

    @staticmethod
    def _create(root, game, version, module, base, token):
        from arclet_cli import projects
        projects.create(base, token, root)

    @staticmethod
    def _link(root, game, version, module, base, token, to):
        """This game becomes the one of an existing project: the Game ID ties them."""
        from arclet_cli import projects
        if not projects.fetch(base, token, to)["project"]["owned"]:
            raise ValueError("You are a tester of this game. Only its author can link it")
        projects.link(root, to)

    @staticmethod
    def _compare(root, game, version, module, base, token):
        """What a sync would change here and on the server. It changes nothing."""
        from arclet_cli.service_sync import Project
        return dict(differences=Project(root, base, token).compare())

    @staticmethod
    def _sync(root, game, version, module, base, token, prefer=None):
        """Send the page in game.json to the saved listing, taking what changed on the website.

        `prefer` is a side for every conflict or for each field of `differences`."""
        from arclet_cli.service_sync import Project
        with contextlib.redirect_stdout(sys.stderr):  # stdout carries the protocol
            Project(root, base, token).sync(prefer)

    @staticmethod
    def _upload(root, game, version, module, base, token):
        from arclet_cli import developer_upload
        package = developer_upload.package(root)
        module.post(base, f"/api/v1/developer/releases/{game}", package.blob, developer_upload.SOURCE,
                    Authorization="Bearer " + token).close()

    @staticmethod
    def uploaded(game, version, module, base, token):
        """This version as the server holds it."""
        try:
            with module.get(base, f"/api/v1/developer/releases/{game}/{version}", Authorization="Bearer " + token) as response:
                return json.loads(response.read(1 << 20))
        except HTTPError as exc:
            if exc.code != 404:
                raise
            exc.close()
            raise ValueError(f"Upload version {version} to the server first") from None

    @staticmethod
    def _fetch(root, game, version, module, base, token, chip):
        """The exact build of the server for the console that runs in Development."""
        auth = dict(Authorization="Bearer " + token)
        release = Account.uploaded(game, version, module, base, token)
        build = next(t for t in release["targets"] if t["target"] == chip)
        if build["status"] != "built":
            raise ValueError(f"The server has not built version {version} for {chip}: {build['status']}")
        with module.get(base, f"/api/v1/developer/builds/{game}/{build['sha512']}", **auth) as response:
            blob = response.read(build["bytes"] + 1)
        if len(blob) != build["bytes"] or hashlib.sha512(blob).hexdigest() != build["sha512"]:
            raise ValueError("The build from the server is damaged. Try again")
        key = server_key(release["source_digest"])
        if blob[-72:-64] != b"ARSG" + bytes.fromhex(key[:8]):
            raise ValueError("The build from the server has an unknown signature. Update Arclet Studio")
        folder = root / "build"
        folder.mkdir(exist_ok=True)
        (folder / f"{game}.development.pub").write_text(key + "\n", "ascii")
        (folder / f"{game}.development.arc").write_bytes(blob)

    @staticmethod
    def _queue(root, game, version, module, base, token, enabled):
        """Matchmaking of this uploaded build in Development. The server keeps it off until the author turns it on."""
        major, minor, patch = map(int, version.split("."))
        body = dict(version=major << 16 | minor << 8 | patch, enabled=enabled, environment="development",
                    buildSHA512=Account.uploaded(game, version, module, base, token)["source_digest"])
        module.post(base, f"/api/v1/developer/matchmaking/{game}", json.dumps(body).encode(),
                    Authorization="Bearer " + token).close()
        return dict(queue=enabled)

    @staticmethod
    def _rebuild(root, game, version, module, base, token):
        module.post(base, f"/api/v1/developer/releases/{game}/{version}/rebuild", b"",
                    Authorization="Bearer " + token).close()

    @staticmethod
    def _submit(root, game, version, module, base, token):
        module.post(base, f"/api/v1/developer/releases/{game}/{version}/submit", b"",
                    Authorization="Bearer " + token).close()

    @staticmethod
    def digest(root):
        from arclet_sdk import bundle
        return bundle.export(root).digest
