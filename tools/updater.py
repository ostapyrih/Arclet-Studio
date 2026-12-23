"""Standalone Studio installer. Runs from the immutable bootstrap, without importing Core."""
import hashlib
import json
import os
from pathlib import Path
import platform
import re
import secrets
import shutil
import subprocess
import sys
import tarfile
import tempfile
import time
import urllib.request
import zipfile

from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PublicKey

REPO = "ostapyrih/Arclet-Studio"
PREFIX = {"desktop": "desktop-v", "studio": "v"}
PYTHON = "python/python.exe" if os.name == "nt" else "python/bin/python3"


def require(condition, message):
    if not condition:
        raise ValueError(message)


def version(value):
    require(isinstance(value, str) and re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+", value), "Expected stable version")
    return tuple(map(int, value.split(".")))


def compatible(desktop, core):
    return (desktop["media"] == core["media"]
            and bool(set(desktop["protocols"]) & set(core["protocols"]))
            and set(desktop["methods"]).issubset(core["methods"]))


def target():
    cpu = platform.machine().lower()
    cpu = {"amd64": "x86_64", "arm64": "aarch64"}.get(cpu, cpu)
    system, suffix = {"linux": ("linux", "unknown-linux-gnu"), "win32": ("windows", "pc-windows-msvc"),
                      "darwin": ("macos", "apple-darwin")}[sys.platform]
    return f"{cpu}-{suffix}", system, {"x86_64": "x64", "aarch64": "arm64"}[cpu]


def persist(path, value):
    with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as out:
        out.write(json.dumps(value).encode())
        out.flush()
        os.fsync(out.fileno())
    Path(out.name).replace(path)


def fetch(url, limit, output=None):
    request = urllib.request.Request(url, headers={"User-Agent": "Arclet-Studio-Updater"})
    with urllib.request.urlopen(request, timeout=25) as response:
        require(response.url.startswith("https://"), "Insecure redirect")
        if output is None:
            data = response.read(limit + 1)
            require(len(data) <= limit, "Oversized release metadata")
            return data
        digest = hashlib.sha256()
        with output.open("xb") as file:
            while chunk := response.read(256 * 1024):
                limit -= len(chunk)
                require(limit >= 0, "Archive too large")
                digest.update(chunk)
                file.write(chunk)
        require(limit == 0, "Incomplete download")
        return digest.hexdigest()


def extract(archive, directory):
    if archive.suffix == ".zip":
        with zipfile.ZipFile(archive) as source:
            for file in source.infolist():
                parts = file.filename.split("/")
                require(not file.filename.startswith("/") and ".." not in parts and
                        ":" not in file.filename and "\\" not in file.filename, "Unsafe ZIP path")
            source.extractall(directory)
    else:
        with tarfile.open(archive, "r:gz") as source:
            source.extractall(directory, filter="data")


def package(name):
    """The archive of this system. Its signed manifest has the same name with .json."""
    triple, system, _ = target()
    return ("core" if name == "studio" else "desktop") + "-" + triple, ".zip" if system == "windows" else ".tar.gz"


class Manager:
    def __init__(self, base, store=None, download=fetch):
        self.base = base.resolve()
        self.config = json.loads((base / "updater/install.json").read_bytes())
        key = hashlib.sha256(str(self.base).encode()).hexdigest()[:24]
        self.store = store or Path.home() / ".arclet/studio/installs" / key
        self.state = self.store / "active.json"
        self.download = download
        # Data of a Mac app lies in Contents/Resources, and a download brings the whole app.
        self.downloaded = self.config.get("downloaded", self.config["executable"])

    def pair(self):
        # A removed download must not keep Studio from starting: step back to the
        # previous pair, then to the bundled one. A newer installer wins over older downloads.
        bundled = self.config["pair"]

        def usable(name, item):
            if "dir" not in item:
                return item["version"] == bundled[name]["version"]
            return (version(item["version"]) >= version(bundled[name]["version"])
                    and (self.store / item["dir"]).is_dir())

        try:
            state = json.loads(self.state.read_bytes())
            for pair in (state["current"], state["previous"]):
                if all(usable(name, pair[name]) for name in PREFIX):
                    return pair
        except (OSError, ValueError, KeyError, TypeError):
            pass  # no update yet, or a damaged disk: what the installer brought always works
        return bundled

    def prune(self):
        """Keep the current and previous pair. A ticket for any older pair can no longer commit.
        Also removes what an update left when it was cut off."""
        state = json.loads(self.state.read_bytes())
        keep = {item.get("dir") for pair in (state["current"], state["previous"]) for item in pair.values()}
        for path in self.store.iterdir():
            if path.is_dir() and path.name.startswith(("tmp", *(c + "-" for c in PREFIX))) and path.name not in keep:
                shutil.rmtree(path, ignore_errors=True)
            elif re.fullmatch(r"[0-9a-f]{32}\.json", path.name):
                path.unlink(missing_ok=True)

    def paths(self, pair):
        def folder(name):
            item = pair[name]
            return self.base if "dir" not in item else self.store / item["dir"]
        entry = self.config["executable"] if "dir" not in pair["desktop"] else self.downloaded
        return dict(desktop=os.path.normpath(folder("desktop") / entry),
                    python=str(folder("studio") / "core" / PYTHON),
                    versions={c: pair[c]["version"] for c in PREFIX},
                    signedUpdates=(self.base / "updater/release.pub").is_file())

    def release(self, name, ver, notes):
        version(ver)
        url = f"https://github.com/{REPO}/releases/download/{PREFIX[name]}{ver}/"
        stem, suffix = package(name)
        raw = self.download(url + stem + ".json", 1024 * 1024)
        sig = self.download(url + stem + ".json.sig", 64)
        public = (self.base / "updater/release.pub").read_bytes()
        Ed25519PublicKey.from_public_bytes(public).verify(sig, raw)
        info = json.loads(raw)
        require((info["schema"], info["component"], info["release_version"]) == (1, name, ver),
                "Wrong component or version")
        _, system, cpu = target()
        filename = stem + suffix
        item = info["assets"][filename]
        require((item["os"], item["arch"]) == (system, cpu) and 0 < item["size"] <= 2**31,
                "Invalid platform asset")
        return dict(version=ver, spec=info["compatibility"], notes=notes[:4000], size=item["size"],
                    sha=item["sha256"], url=url+filename)

    def check(self):
        pair = self.pair()
        require(self.paths(pair)["signedUpdates"], "This preview has no trusted release key")
        rows = json.loads(self.download(f"https://api.github.com/repos/{REPO}/releases?per_page=100", 8 << 20))
        updates, errors = {}, {}
        for name, prefix in PREFIX.items():
            # Every system publishes itself when it is built; the signature arrives last.
            ready = package(name)[0] + ".json.sig"
            versions = {r["tag_name"][len(prefix):]: r.get("body") or "" for r in rows
                        if not r["draft"] and not r["prerelease"] and
                        any(item["name"] == ready for item in r["assets"]) and
                        re.fullmatch(prefix + r"[0-9]+\.[0-9]+\.[0-9]+", r["tag_name"])}
            ver = max(versions, key=version, default="0.0.0")
            if version(ver) <= version(pair[name]["version"]):
                continue
            try:
                updates[name] = self.release(name, ver, versions[ver])
            except Exception:
                errors[name] = f"Could not verify {prefix}{ver} for this platform"
        for name, item in updates.items():
            single = {**pair, name: item}
            both = {**pair, **updates}
            item["alone"] = compatible(single["desktop"]["spec"], single["studio"]["spec"])
            item["together"] = compatible(both["desktop"]["spec"], both["studio"]["spec"])
        return dict(updates=updates, errors=errors)

    def install(self, name, item):
        with tempfile.TemporaryDirectory(dir=self.store) as work:
            folder = Path(work)
            archive = folder / item["url"].split("/")[-1]
            require(self.download(item["url"], item["size"], archive) == item["sha"], "Archive SHA-256 mismatch")
            unpacked = folder / "unpacked"
            unpacked.mkdir()
            extract(archive, unpacked)
            entry = "core/" + PYTHON if name == "studio" else self.downloaded
            require((unpacked / entry).is_file() and (unpacked / entry).resolve().is_relative_to(unpacked.resolve()),
                    "Missing executable")
            dest = name + "-" + item["version"] + "-" + secrets.token_hex(6)
            unpacked.rename(self.store / dest)
        return dict(version=item["version"], spec=item["spec"], dir=dest)

    def probe(self, pair):
        exe = self.paths(pair)["python"]
        req = b'{"jsonrpc":"2.0","id":1,"method":"core.info"}\n'
        result = subprocess.run([exe, "-IB", "-m", "arclet_studio", "serve", "--stdio"],
                                input=req, capture_output=True, timeout=25, check=True)
        info = json.loads(result.stdout)["result"]
        spec = dict(protocols=[info["protocol"]], media=info["media"], methods=info["methods"])
        require(info["version"] == pair["studio"]["version"] and compatible(pair["desktop"]["spec"], spec),
                "Core handshake failed")

    def prepare(self, choices):
        self.store.mkdir(parents=True, exist_ok=True)
        old = self.pair()
        require(choices and choices.keys() <= PREFIX.keys(), "Select Core or Desktop")
        pair = old.copy()
        for name, ver in choices.items():
            require(version(ver) > version(old[name]["version"]), "Version already installed")
            pair[name] = self.release(name, ver, "")
        require(compatible(pair["desktop"]["spec"], pair["studio"]["spec"]), "Update both components together")
        installed = []
        try:
            for name in choices:
                pair[name] = self.install(name, pair[name])
                installed.append(self.store / pair[name]["dir"])
            self.probe(pair)
            token = secrets.token_hex(16)
            persist(self.ticket(token), dict(old=old, pair=pair))
        except BaseException:
            for path in installed:
                shutil.rmtree(path, ignore_errors=True)
            raise
        return dict(self.paths(pair), token=token)

    def ticket(self, token):
        require(re.fullmatch("[0-9a-f]{32}", token), "Invalid activation ticket")
        return self.store / (token + ".json")

    def candidate(self, token):
        data = json.loads(self.ticket(token).read_bytes())
        require(self.pair() == data["old"], "Installation changed during update")
        return data["pair"]

    def commit(self, token, actual):
        with (self.store / "switch.lock").open("a+b") as lock:
            if os.name == "nt":
                import msvcrt
                msvcrt.locking(lock.fileno(), msvcrt.LK_NBLCK, 1)
            else:
                import fcntl
                fcntl.flock(lock.fileno(), fcntl.LOCK_EX)
            pair = self.candidate(token)
            require(actual == self.paths(pair)["versions"], "Wrong application version")
            if hasattr(os, "sync"):
                os.sync()  # the files before the record that names them
            persist(self.state, dict(current=pair, previous=self.pair()))
            self.prune()
        return self.paths(pair)

    def launch(self, pair, token="", args=()):
        env = dict(os.environ, ARCLET_STUDIO_BASE=str(self.base), ARCLET_STUDIO_TRIAL=token)
        return subprocess.Popen([self.paths(pair)["desktop"], *args], env=env, cwd=self.base,
                                stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)

    def restart(self, token, window, timeout=60):
        pair = self.candidate(token)
        persist(self.store / "window.json", window)
        child = None
        try:
            child = self.launch(pair, token)
            deadline = time.monotonic() + timeout
            while time.monotonic() < deadline and child.poll() is None:
                if self.pair() == pair:
                    return
                time.sleep(.2)
        except OSError:
            pass
        if self.pair() != pair:
            self.ticket(token).unlink(missing_ok=True)
            if child is not None and child.poll() is None:
                child.kill()
                child.wait()
            self.launch(self.pair())

    def command(self, action, params):
        if action == "resolve":
            token = params.get("token")
            pair = self.candidate(token) if token else self.pair()
            window = self.store / "window.json"
            return dict(self.paths(pair), window=json.loads(window.read_bytes()) if window.exists() else {})
        if action == "check":
            return self.check()
        if action == "prepare":
            return self.prepare(params["choices"])
        if action == "commit":
            return self.commit(params["token"], params["actual"])
        if action == "restart":
            self.restart(params["token"], params["window"])
            return {}
        raise ValueError("Unknown updater operation")


if __name__ == "__main__":
    try:
        manager = Manager(Path(__file__).resolve().parents[1])
        if sys.argv[1] == "forget":  # the uninstaller removes the downloaded versions
            shutil.rmtree(manager.store, ignore_errors=True)
            sys.exit()
        print(json.dumps(manager.command(sys.argv[1], json.load(sys.stdin.buffer))))
    except Exception as exc:
        sys.exit(str(exc) or type(exc).__name__)
