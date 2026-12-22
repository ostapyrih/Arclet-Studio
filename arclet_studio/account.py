"""Arclet ID sign-in and the server builds of the open project, through Arclet CLI.

The network answers in its own time, so each request runs in a thread and reports
with an `account` or `release` event. The credential stays in the system's store and
never enters the protocol.
"""
import json
import threading
from urllib.error import HTTPError

import arclet_sdk as sdk


def cli():
    try:
        from arclet_cli import developer_cli
    except ImportError as exc:
        raise ValueError("Install Arclet CLI to use Arclet ID") from exc
    return developer_cli


def reason(exc):
    if isinstance(exc, HTTPError):
        with exc:
            text = exc.read(256).decode("utf-8", "replace").strip()
        return f"HTTP {exc.code}: {text}" if text else f"HTTP {exc.code}"
    return str(exc) or type(exc).__name__


class Account:
    def __init__(self, notify):
        self.notify = notify
        self.waiting = None  # set to give up the sign-in in progress
        self.reading = threading.Lock()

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

    def release(self, root):
        """The state of this version's targets. One request at a time."""
        meta = sdk.metadata(root)
        game, version = sdk.game_id(meta.get("id")), str(meta.get("version"))
        module, base, store = self.store()
        if self.reading.acquire(blocking=False):
            try:
                self.background(self._release, root, game, version, module, base, store)
            except RuntimeError:
                self.reading.release()
                raise
        return {}

    def _release(self, root, game, version, module, base, store):
        result = dict(event="release", path=str(root), game=game, version=version,
                      page=f"{base}/developer/games/{game}/?view=builds")
        try:
            token = store.read()
            if not token:
                raise ValueError("Sign in to Arclet ID")
            try:
                with module.get(base, f"/api/v1/developer/releases/{game}/{version}",
                                Authorization="Bearer " + token) as response:
                    data = json.loads(response.read(1 << 20))
                result["targets"] = [{k: t[k] for k in ("target", "status", "bytes", "sha512", "error") if k in t}
                                     for t in data["targets"]]
                result["changed"] = self.digest(root) != data["source_digest"]
            except HTTPError as exc:
                if exc.code == 401:
                    result["signedOut"] = True
                if exc.code != 404:
                    raise
                exc.close()
                result["targets"] = []  # this version was never uploaded
        except (OSError, KeyError, TypeError, ValueError) as exc:
            result["reason"] = reason(exc)
        finally:
            self.reading.release()
        self.notify(result)

    @staticmethod
    def digest(root):
        from arclet_sdk import bundle
        return bundle.export(root).digest
