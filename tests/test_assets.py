"""Assets through the real SDK converters. Set ARCLET_TEST_SDK to its root to run."""
import base64
import json
import os
from pathlib import Path
import struct
import tempfile
import unittest
from unittest.mock import patch
import wave
import zlib

import arclet_sdk as sdk
from arclet_studio.core import Core


def png(path, w, h, pixel):
    raw = b"".join(b"\0" + b"".join(bytes(pixel(x, y)) for x in range(w)) for y in range(h))
    chunk = lambda kind, data: struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
    path.write_bytes(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 6, 0, 0, 0)) +
                     chunk(b"IDAT", zlib.compress(raw)) + chunk(b"IEND", b""))


BDF = """STARTFONT 2.1
FONTBOUNDINGBOX 8 8 0 0
STARTPROPERTIES 1
FONT_ASCENT 8
ENDPROPERTIES
CHARS 1
STARTCHAR A
ENCODING 65
DWIDTH 8 0
BBX 8 8 0 0
BITMAP
18
24
42
7E
42
42
42
00
ENDCHAR
ENDFONT
"""


@unittest.skipUnless(os.environ.get("ARCLET_TEST_SDK"), "needs the SDK converters")
class AssetsTest(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.home = Path(temp.name).resolve()
        for target in (patch.dict(os.environ, ARCLET_HOME=str(self.home / "home")),
                       patch.object(sdk, "sdk_root", return_value=Path(os.environ["ARCLET_TEST_SDK"]))):
            target.start()
            self.addCleanup(target.stop)
        self.core = Core(lambda _: None)
        self.addCleanup(self.core.close)
        self.rpc = self.core.methods()
        self.out = self.home / "outside"
        self.out.mkdir()
        # Two 8x8 frames: a red block, then a black one with a transparent corner.
        png(self.out / "hero.png", 16, 8, lambda x, y: (255, 0, 77, 255) if x < 8 else
            (0, 0, 0, 0 if x == 8 and y == 0 else 255))

    def open(self, scenes=True):
        self.root = self.home / "game"
        self.root.mkdir()
        (self.root / "game.json").write_text(json.dumps(dict(id="game", sdk="0.2.11", name={"en": "Game"})))
        (self.root / "assets").mkdir()
        if scenes:
            (self.root / "scenes").mkdir()
            (self.root / "studio.json").write_text(json.dumps(dict(schema=1, start="main", assets={}, runtime={})))
            (self.root / "scenes/main.scene.json").write_text(
                json.dumps(dict(schema=1, id="main", name="Main", objects=[])))
        self.rpc["project.open"](str(self.root))

    def add(self, name, text=None):
        if text is not None:
            (self.out / name).write_text(text, encoding="utf-8")
        return self.rpc["project.add"]("asset", "assets", source=str(self.out / name))["path"]

    def manifest(self):
        return {e["name"]: e for e in json.loads((self.root / "assets.json").read_text())}

    def test_sprite(self):
        self.open()
        path = self.add("hero.png")
        entry = self.manifest()["hero"]
        self.assertEqual(entry, dict(type="sprite", file=path, name="hero", bpp=4, transparent=1))
        self.assertEqual(json.loads((self.root / "studio.json").read_text())["assets"], {"hero_art": "hero"})
        row, = self.rpc["asset.inspect"](path)["assets"]
        self.assertEqual((row["id"], row["result"]["bytes"], row["result"]["warnings"]), ("hero_art", 128, []))
        cut = dict(entry, frame=[8, 8])
        result = self.rpc["asset.preview"](cut, "hero")
        self.assertEqual((result["variants"]["color"]["frames"], result["bytes"]), (2, 128))
        self.assertEqual(result["variants"]["mono"]["frames"], 2)
        game = json.loads((self.root / "game.json").read_text())
        (self.root / "game.json").write_text(json.dumps(dict(game, display=["color"])))
        self.assertEqual(self.rpc["asset.preview"](cut, "hero")["bytes"], 64)
        self.assertNotIn("frame", self.manifest()["hero"])
        self.assertTrue(any("transparent index" in w for w in
                            self.rpc["asset.preview"](dict(cut, transparent=0), "hero")["warnings"]))
        for bad in (dict(frame=[5, 8]), dict(frame=[0, 8]), dict(bpp=2), dict(transparent=16), dict(name="int"),
                    dict(file="../hero.png"), dict(tiles="x"), dict(type="model")):
            with self.assertRaises(ValueError, msg=bad):
                self.rpc["asset.apply"](dict(entry, **bad), "hero")
        self.assertEqual(self.manifest()["hero"], entry)
        self.rpc["asset.apply"](dict(cut, name="player"), "hero")
        self.assertEqual(json.loads((self.root / "studio.json").read_text())["assets"], {"hero_art": "player"})
        # An image has its own look on each display.
        image = dict(type="image", name="player", file=path, size=[8, 4], mono_dither=True)
        self.assertEqual(set(self.rpc["asset.apply"](image, "player")["variants"]), {"color", "mono"})
        self.rpc["asset.remove"]("player")
        self.assertEqual((self.manifest(), json.loads((self.root / "studio.json").read_text())["assets"]), ({}, {}))
        self.assertTrue((self.root / path).exists())

    def test_used_sprite_stays(self):
        self.open()
        path = self.add("hero.png")
        scene = self.root / "scenes/main.scene.json"
        scene.write_text(json.dumps(dict(schema=1, id="main", name="Main", objects=[dict(id="o", name="O", components=[
            dict(id="s", type="Sprite", asset="hero_art")])])))
        for call in (lambda: self.rpc["asset.remove"]("hero"),
                     lambda: self.rpc["asset.apply"](dict(type="palette", name="hero", file=path), "hero")):
            with self.assertRaisesRegex(ValueError, "missing asset hero_art"):
                call()
        self.assertIn("hero", self.manifest())
        self.assertFalse(self.rpc["editor.open"]()["dirty"])

    def test_palette_and_tilemap(self):
        self.open()
        self.add("hero.png")
        self.assertEqual(self.add("level.csv", "0,1,-1\n1,0\n"), "assets/level.csv")
        row, = self.rpc["asset.inspect"]("assets/level.csv")["assets"]
        result = row["result"]
        self.assertEqual((result["columns"], result["rows"], base64.b64decode(result["cells"])),
                         (3, 2, bytes([0, 1, 255, 1, 0, 255])))
        self.assertIn("tile 1 does not exist (1 tiles)", " ".join(result["warnings"]))
        self.rpc["asset.apply"](dict(self.manifest()["hero"], frame=[8, 8], name="tiles"), "hero")
        self.assertEqual(self.manifest()["level"]["tiles"], "tiles")
        row, = self.rpc["asset.inspect"]("assets/level.csv")["assets"]
        self.assertEqual((row["result"]["warnings"], row["result"]["bytes"]), ([], 6))
        with self.assertRaisesRegex(ValueError, "used by level"):
            self.rpc["asset.remove"]("tiles")
        colors = self.rpc["asset.apply"](dict(type="palette", name="pal", file="assets/hero.png"))
        self.assertEqual((colors["palette"], colors["bytes"]), ([0xf809, 0], 4))
        self.assertEqual(len(self.rpc["asset.inspect"]("assets/hero.png")["assets"]), 2)
        # The map moves behind tiles that were added after it.
        self.rpc["asset.apply"](dict(type="sprite", name="late", file="assets/hero.png", frame=[8, 8], bpp=8))
        self.rpc["asset.apply"](dict(self.manifest()["level"], tiles="late"), "level")
        self.assertEqual(list(self.manifest())[-1], "level")

    def test_sound_text_and_font(self):
        self.open(scenes=False)
        with wave.open(str(self.out / "boom.wav"), "wb") as out:
            out.setnchannels(1), out.setsampwidth(2), out.setframerate(22050)
            out.writeframes(struct.pack("<2205h", *([16000, -16000] * 1102 + [0])))
        self.add("boom.wav")
        self.add("theme.song", "tempo 100\nchannels 2\nloop 0\nsample 1 boom\nC-5 A Q | C-3 C S\n... | ...\n")
        self.add("text.json", json.dumps({"en": {"start": "Start", "end": "End"}, "uk": {"start": "Почати"}}))
        self.add("pixel.bdf", BDF)
        self.add("notes.txt", "nothing for the game")
        self.assertEqual({n: e["type"] for n, e in self.manifest().items()},
                         dict(boom="sample", theme="song", text="strings", pixel="font"))

        def result(path):
            row, = self.rpc["asset.inspect"]("assets/" + path)["assets"]
            return row["result"]
        sound = result("boom.wav")
        self.assertEqual((sound["rate"], sound["seconds"], sound["bytes"]), (11025, .1, 1102))
        self.assertEqual((result("theme.song")["seconds"], result("theme.song")["loop"]), (.2, 0))
        listen = self.rpc["asset.listen"]
        for wrong, reason in ((dict(name="text"), "only a sound"), (dict(name="gone"), "no asset"),
                              (dict(name="boom", volume=16), "volume"), (dict(name="boom", pan=101), "pan")):
            with self.assertRaisesRegex(ValueError, reason):
                listen(**wrong)
        text = result("text.json")
        self.assertEqual(text["strings"][1], dict(key="end", en="End", uk=None))
        self.assertEqual(text["bytes"], sum(len(v.encode()) + 5 for v in ("Start", "End", "Почати", "End")))
        self.assertIn("English is used", text["warnings"][0])
        font = result("pixel.bdf")
        self.assertEqual((font["codes"], base64.b64decode(font["bits"])[0], font["bytes"]), ([65], 0x18, 10))
        (self.out / "bad.wav").write_text("no sound")
        with self.assertRaisesRegex(ValueError, "not a WAV file"):
            self.add("bad.wav")
        self.assertFalse((self.root / "assets/bad.wav").exists())

    def test_original(self):
        self.open()
        path = self.add("hero.png")
        source = self.out / "hero.png"
        state = lambda: self.rpc["asset.inspect"](path)["original"]
        flagged = lambda: [r["path"] for r in self.rpc["project.files"]()["entries"] if r.get("changed")]
        self.assertEqual(state(), dict(source=str(source), missing=False, changed=False, edited=False))
        png(source, 8, 8, lambda x, y: (255, 163, 0, 255))
        self.assertTrue(state()["changed"])
        self.assertEqual(flagged(), [path])
        self.assertEqual(self.rpc["asset.reimport"](path)["size"], [8, 8])
        self.assertEqual((state()["changed"], flagged()), (False, []))
        good = (self.root / path).read_bytes()
        source.write_text("broken")
        with self.assertRaisesRegex(ValueError, "not a PNG"):
            self.rpc["asset.reimport"](path)
        self.assertEqual((self.root / path).read_bytes(), good)
        source.unlink()
        self.assertTrue(state()["missing"])


if __name__ == "__main__":
    unittest.main()
