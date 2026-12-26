import hashlib
import io
import json
from pathlib import Path
import shutil
import tempfile
import unittest
from unittest.mock import patch, Mock
import zipfile

from cryptography.exceptions import InvalidSignature
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey

from tools import updater as u
from arclet_studio.core import Core


def spec(protocol):
    return dict(protocols=[protocol], methods=["core.info"], media="mmap-v2")


class UpdatesTest(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        base = self.root = Path(temp.name)
        (base / "updater").mkdir()
        self.key = Ed25519PrivateKey.generate()
        (base / "updater/release.pub").write_bytes(self.key.public_key().public_bytes_raw())
        self.original = {name:dict(version="1.0.0", spec=spec("1")) for name in u.PREFIX}
        (base / "updater/install.json").write_text(json.dumps(dict(pair=self.original, executable="app.exe")))
        self.data = {}
        self.rows = []
        self.manager = u.Manager(base, base / "state", self.fetch)
        target = patch.object(u, "target", return_value=("x86_64-pc-windows-msvc", "windows", "x64"))
        target.start()
        self.addCleanup(target.stop)

    def fetch(self, url, limit, output=None):
        if url.startswith("https://api.github.com/"):
            return json.dumps(self.rows).encode()
        raw = self.data[url.split("/download/")[1]]
        if output:
            output.write_bytes(raw)
            return hashlib.sha256(raw).hexdigest()
        return raw

    def add(self, name, protocol="1", ver="1.1.0", unsafe=False):
        tag = u.PREFIX[name] + ver
        stem = ("desktop" if name == "desktop" else "core") + "-x86_64-pc-windows-msvc"
        asset = stem + ".zip"
        self.rows.append(dict(tag_name=tag, prerelease=False, draft=False, body="Release notes",
                              assets=[dict(name=stem + ".json.sig")]))
        archive = io.BytesIO()
        with zipfile.ZipFile(archive, "w") as z:
            z.writestr("app.exe" if name == "desktop" else "core/" + u.PYTHON, b"binary")
            if unsafe:
                z.writestr("../outside", b"no")
        data = self.data[tag + "/" + asset] = archive.getvalue()
        item = dict(os="windows", arch="x64", size=len(data), sha256=hashlib.sha256(data).hexdigest())
        raw = json.dumps(dict(schema=1, component=name, release_version=ver,
                              compatibility=spec(protocol), assets={asset:item})).encode()
        self.data[f"{tag}/{stem}.json"] = raw
        self.data[f"{tag}/{stem}.json.sig"] = self.key.sign(raw)
        return tag + "/" + asset

    def test_mac_app_downloads_whole_and_never_changes_itself(self):
        base = self.root / "Applications/Arclet Studio.app/Contents/Resources"
        (base / "updater").mkdir(parents=True)
        entry = "Arclet Studio.app/Contents/MacOS/Arclet Studio"
        (base / "updater/release.pub").write_bytes(self.key.public_key().public_bytes_raw())
        (base / "updater/install.json").write_text(json.dumps(dict(
            pair=self.original, executable="../MacOS/Arclet Studio", downloaded=entry)))
        m = u.Manager(base, self.root / "mac", self.fetch)
        self.assertEqual(Path(m.paths(m.pair())["desktop"]),
                         self.root.resolve() / "Applications/Arclet Studio.app/Contents/MacOS/Arclet Studio")
        self.add("desktop")
        content = io.BytesIO()
        with zipfile.ZipFile(content, "w") as z:
            z.writestr(entry, b"binary")
        raw = content.getvalue()
        for name in [name for name in self.data if name.endswith(".zip")]:
            self.data[name] = raw
        info = json.loads(self.data["desktop-v1.1.0/desktop-x86_64-pc-windows-msvc.json"])
        [item] = info["assets"].values()
        item.update(size=len(raw), sha256=hashlib.sha256(raw).hexdigest())
        signed = json.dumps(info).encode()
        self.data["desktop-v1.1.0/desktop-x86_64-pc-windows-msvc.json"] = signed
        self.data["desktop-v1.1.0/desktop-x86_64-pc-windows-msvc.json.sig"] = self.key.sign(signed)
        with patch.object(m, "probe"):
            staged = m.prepare({"desktop": "1.1.0"})
        self.assertTrue(Path(staged["desktop"]).resolve().is_relative_to(self.root.resolve() / "mac"), staged)
        self.assertTrue(staged["desktop"].replace("\\", "/").endswith(entry))
        self.assertTrue(Path(staged["desktop"]).is_file())

    def test_select_independent_versions_and_offline_restart(self):
        m = self.manager
        self.add("studio")
        self.add("desktop")
        self.rows.extend([dict(tag_name="v2.0.0", draft=True, prerelease=False, assets=[]),
                          dict(tag_name="desktop-v2.0.0-rc1", draft=False, prerelease=False, assets=[])])
        self.assertTrue(m.check()["updates"]["studio"]["alone"])
        for name in ("studio", "desktop"):
            old = m.pair()
            with patch.object(m, "probe"):
                staged = m.prepare({name:"1.1.0"})
            self.assertEqual(m.pair(), old)
            with self.assertRaises(ValueError):
                m.commit(staged["token"], {})
            m.commit(staged["token"], staged["versions"])
            self.assertEqual(json.loads(m.state.read_bytes())["previous"], old)
            offline = u.Manager(self.root, m.store, Mock(side_effect=OSError))
            self.assertEqual(offline.command("resolve", {})["versions"], staged["versions"])

    def test_a_release_waits_for_this_system_only(self):
        self.add("studio")
        self.rows.append(dict(tag_name="v1.2.0", prerelease=False, draft=False, body="", assets=[
            dict(name="core-x86_64-unknown-linux-gnu.json.sig"), dict(name="core-x86_64-pc-windows-msvc.zip"),
            dict(name="core-x86_64-pc-windows-msvc.json")]))
        found = self.manager.check()
        self.assertEqual((found["updates"]["studio"]["version"], found["errors"]), ("1.1.0", {}))

    def test_keeps_two_pairs_and_survives_removed_download(self):
        m = self.manager
        for ver in ("1.1.0", "1.2.0", "1.3.0"):
            self.add("studio", ver=ver)
            with patch.object(m, "probe"):
                staged = m.prepare({"studio": ver})
            m.commit(staged["token"], staged["versions"])
        self.add("studio", ver="1.4.0")
        with patch.object(m, "probe", side_effect=ValueError("bad")), self.assertRaises(ValueError):
            m.prepare({"studio": "1.4.0"})
        folders = sorted(p.name.rsplit("-", 1)[0] for p in m.store.iterdir() if p.is_dir())
        self.assertEqual(folders, ["studio-1.2.0", "studio-1.3.0"])
        for expected in ("1.2.0", "1.0.0"):
            shutil.rmtree(m.store / m.pair()["studio"]["dir"])
            self.assertEqual(m.command("resolve", {})["versions"]["studio"], expected)

    def test_newer_installer_replaces_older_downloads(self):
        m = self.manager
        self.add("studio")
        with patch.object(m, "probe"):
            staged = m.prepare({"studio": "1.1.0"})
        m.commit(staged["token"], staged["versions"])
        for bundled, expected in (("1.0.0", "1.1.0"), ("1.2.0", "1.2.0")):
            pair = {**self.original, "studio": dict(version=bundled, spec=spec("1"))}
            m.config["pair"] = pair
            self.assertEqual(m.pair()["studio"]["version"], expected)
        # The Desktop in the base folder is no longer the one the download was paired with.
        m.config["pair"] = {**self.original, "desktop": dict(version="1.0.1", spec=spec("1"))}
        self.assertEqual(m.pair(), m.config["pair"])

    def test_store_with_symlinked_parent(self):
        link = self.root / "alias"
        try:
            link.symlink_to(self.root, target_is_directory=True)
        except OSError:
            self.skipTest("Directory symlinks unavailable")
        manager = u.Manager(self.root, link / "state", self.fetch)
        self.add("desktop")
        with patch.object(manager, "probe"):
            staged = manager.prepare({"desktop": "1.1.0"})
        self.assertTrue(Path(staged["desktop"]).is_file())

    def test_pair_only_and_failed_launch(self):
        self.add("studio", "2")
        self.add("desktop", "2")
        m = self.manager
        for item in m.check()["updates"].values():
            self.assertFalse(item["alone"])
            self.assertTrue(item["together"])
        with self.assertRaisesRegex(ValueError, "both"):
            m.prepare({"studio":"1.1.0"})
        with patch.object(m, "probe"):
            staged = m.prepare({c:"1.1.0" for c in u.PREFIX})
        with patch.object(m, "launch") as launch:
            launch.return_value.poll.return_value = 1
            m.restart(staged["token"], {"path":"game"})
            launch.assert_called_with(self.original)
        self.assertEqual(m.pair(), self.original)
        self.assertFalse(m.ticket(staged["token"]).exists())

    def test_tampering_and_wrong_signer_before_extraction(self):
        asset = self.add("studio")
        m = self.manager
        self.data[asset] += b"!"
        with patch.object(u, "extract") as unpack:
            with self.assertRaisesRegex(ValueError, "SHA-256"):
                m.prepare({"studio":"1.1.0"})
            self.data["v1.1.0/core-x86_64-pc-windows-msvc.json.sig"] = bytes(64)
            with self.assertRaises(InvalidSignature):
                m.prepare({"studio":"1.1.0"})
            unpack.assert_not_called()
        self.assertEqual(m.pair(), self.original)

    def test_wrong_version_or_protocol_rejected(self):
        self.add("studio")
        for version, protocol in [("0.9.9","1"), ("1.1.0","2")]:
            reply = dict(version=version, protocol=protocol, methods=["core.info"], media="mmap-v2")
            with patch.object(u.subprocess,"run",return_value=Mock(stdout=json.dumps(dict(result=reply)))):
                with self.assertRaisesRegex(ValueError, "handshake"):
                    self.manager.prepare({"studio":"1.1.0"})
        self.assertEqual(self.manager.pair(), self.original)

    def test_interrupted_download(self):
        """The connection drops half way: nothing changes and the next try works."""
        self.add("studio")
        m = self.manager

        class Reply(io.BytesIO):
            url = "https://example.test/file"

        def cut(url, limit, output=None):
            if output is None:
                return self.fetch(url, limit)
            with patch.object(u.urllib.request, "urlopen", return_value=Reply(self.data[url.split("/download/")[1]][:-9])):
                return u.fetch(url, limit, output)

        m.download = cut
        with self.assertRaisesRegex(ValueError, "Incomplete download"):
            m.prepare({"studio": "1.1.0"})
        self.assertEqual((m.pair(), list(m.store.iterdir())), (self.original, []))
        m.download = self.fetch
        with patch.object(m, "probe"):
            staged = m.prepare({"studio": "1.1.0"})
        m.commit(staged["token"], staged["versions"])
        self.assertEqual(m.pair()["studio"]["version"], "1.1.0")

    def test_power_cut(self):
        """Studio is killed while it unpacks, then before the new version has started."""
        self.add("studio")
        m = self.manager
        (m.store / "tmpcut/unpacked").mkdir(parents=True)
        with patch.object(m, "probe"):
            forgotten = m.prepare({"studio": "1.1.0"})
        again = u.Manager(self.root, m.store, self.fetch)
        self.assertEqual(again.pair(), self.original)
        with patch.object(again, "probe"):
            staged = again.prepare({"studio": "1.1.0"})
        again.commit(staged["token"], staged["versions"])
        self.assertEqual([p.name for p in m.store.iterdir() if p.is_dir()], [again.pair()["studio"]["dir"]])
        self.assertFalse(m.ticket(forgotten["token"]).exists())
        for damage in (b"", b"{}", b"[]", b"\0" * 64):
            m.state.write_bytes(damage)
            self.assertEqual(again.command("resolve", {})["versions"], {c: "1.0.0" for c in u.PREFIX})

    def test_two_windows_update_at_once(self):
        self.add("studio")
        self.add("desktop")
        m = self.manager
        with patch.object(m, "probe"):
            first, second = m.prepare({"studio": "1.1.0"}), m.prepare({"desktop": "1.1.0"})
        m.commit(first["token"], first["versions"])
        with self.assertRaises((ValueError, OSError)):
            m.commit(second["token"], second["versions"])
        self.assertEqual(m.command("resolve", {})["versions"], first["versions"])

    def test_invalid_archive(self):
        self.add("desktop", unsafe=True)
        with self.assertRaisesRegex(ValueError, "Unsafe"):
            self.manager.prepare({"desktop":"1.1.0"})

    def test_project_sdk_only(self):
        core = Core(lambda _: None)
        self.addCleanup(core.close)
        game = self.root / "game.json"
        game.write_text('{"id":"test","sdk":"0.2.11"}')
        core.open(self.root)
        with patch("arclet_studio.core.sdk.RELEASES", {"0.2.11": ()}), patch.object(core,"start") as start:
            core.methods()["sdk.install"]()
            start.assert_called_once_with("sdk.install", pin="0.2.11")
            with self.assertRaisesRegex(ValueError, "catalog"):
                core.methods()["sdk.install"](version="9.9.9")
            self.assertEqual(game.read_text(), '{"id":"test","sdk":"0.2.11"}')
