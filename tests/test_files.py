import json
import os
from pathlib import Path
import shutil
import tempfile
import unittest
from unittest.mock import patch

import arclet_sdk as sdk
from arclet_studio import projects
from arclet_studio.core import Core

PIXEL = Path(__file__).resolve().parents[1] / "arclet_studio/templates/2d/assets/hero.png"


class FilesTest(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.home = Path(temp.name).resolve()
        env = patch.dict(os.environ, ARCLET_HOME=str(self.home / "home"))
        env.start()
        self.addCleanup(env.stop)
        self.core = Core(lambda _: None)
        self.addCleanup(self.core.close)

        def make(root, title, *, pin):
            root.mkdir()
            (root / "main.cpp").write_text("")
            (root / "game.json").write_text(json.dumps(dict(id=root.name, sdk=pin, name={"en": title})))
            return sdk.Project(root, root.name, root)

        rows = [dict(version=v, installed=True, published=True, compatible=v == "0.2.6") for v in ("0.2.6", "0.2.0")]
        for target in (patch.object(sdk.Project, "create", side_effect=make),
                       patch.object(projects, "catalog", return_value=rows)):
            target.start()
            self.addCleanup(target.stop)
        self.rpc = self.core.methods()

    def make(self, template, name="game", **params):
        path = self.home / name
        self.rpc["project.create"](str(path), "Title", template=template, **params)
        return path

    def paths(self):
        return {r["path"]: r["kind"] for r in self.rpc["project.files"]()["entries"]}

    def test_templates(self):
        for template in projects.TEMPLATES:
            root = self.make(template, "game-" + template, display=["mono"])
            meta = json.loads((root / "game.json").read_text())
            self.assertEqual((meta["id"], meta["display"]), (root.name, ["mono"]))
            tree = self.rpc["project.files"]()
            self.assertEqual(tree["scenes"], template != "code")
            self.assertNotIn("problem", tree)
            self.assertEqual((root / "main.cpp").exists(), template == "code")
            if template != "code":
                self.assertTrue(self.rpc["scene.layout"](tree["start"])["objects"])
        self.assertFalse(list(self.home.glob(".arclet-new-*")))
        for bad in (dict(template="3d"), dict(template="2d", sdk="0.2.0"), dict(template="2d", display=[]),
                    dict(template="2d", display=["vga"]), dict(template="2d", name="Bad Name")):
            with self.assertRaises(ValueError):
                self.make(**dict(dict(name="other"), **bad))
        self.assertFalse((self.home / "other").exists())

    def test_layout(self):
        self.make("platformer")
        rows = {o["id"]: o for o in self.rpc["scene.layout"]("level1")["objects"]}
        self.assertEqual(rows["l1_coin1"]["sprites"], [dict(asset="coin_art", x=64, y=30, frame=0)])
        self.assertEqual((rows["l1_hero"]["scripts"], rows["l1_coin1"]["prefab"]),
                         (["scripts/player.cpp"], "coin"))
        self.assertTrue(rows["l1_ground"]["tiles"][0]["solid"])
        self.assertEqual(rows["l1_counter"]["texts"][0]["uk"], "МОНЕТИ {}")
        self.assertEqual((rows["l1_door"]["marks"], rows["l1_counter"]["anchor"]), (["Exit"], "top-left"))
        with self.assertRaises(ValueError):
            self.rpc["scene.layout"]("missing")

    def test_add(self):
        root = self.make("2d")
        add = self.rpc["project.add"]
        add("folder", "scenes", "world")
        self.assertEqual(add("scene", "scenes/world", "cave")["path"], "scenes/world/cave.scene.json")
        self.assertEqual(add("script", "scripts", "big-boss")["path"], "scripts/big-boss.cpp")
        with patch("arclet_studio.assets.Assets.convert", return_value=dict(warnings=[])):  # it needs the real SDK
            self.assertEqual(add("asset", "assets", source=str(PIXEL), name="boss")["path"], "assets/boss.png")
        studio = json.loads((root / "studio.json").read_text())
        self.assertEqual(studio["runtime"]["scripts"]["scripts/big-boss.cpp"], dict(type="BigBoss", fields={}))
        self.assertIn("game_scripts::BigBoss", (root / "scripts/big-boss.cpp").read_text())
        self.assertEqual(studio["assets"], {"hero_art": "hero", "boss_art": "boss"})
        kinds = self.paths()
        self.assertEqual((kinds["scenes/world/cave.scene.json"], kinds["scripts/big-boss.cpp"],
                          kinds["assets/boss.png"], kinds["scripts"]), ("scene", "script", "image", "folder"))
        self.assertFalse(self.rpc["editor.open"]()["dirty"])
        add("script", "scripts", "walk", object="hero")
        hero = self.rpc["editor.open"]()["files"]["scenes/main.scene.json"]["objects"][-1]
        self.assertEqual([c["source"] for c in hero["components"] if c["type"] == "Script"], ["scripts/walk.cpp"])
        before = self.paths()
        for bad in (("folder", "", "Scripts"), ("folder", "", "build"), ("folder", "..", "x"), ("folder", "", "a/b"),
                    ("folder", "", "con"), ("scene", "scripts", "x"), ("scene", "scenes", "main"),
                    ("scene", "scenes", "cave"), ("script", "", "x"), ("script", "scripts", "BIG-boss"),
                    ("script", "scripts/missing", "x"), ("asset", "assets", "x", str(root / "missing.png")),
                    ("other", "", "x")):
            with self.assertRaises(ValueError, msg=bad):
                add(*bad)
        self.assertEqual(self.paths(), before)

    def test_external_change_and_draft(self):
        root = self.make("2d")
        self.rpc["editor.open"]()
        path = root / "scenes/main.scene.json"
        path.write_text(path.read_text().replace('"Main"', '"Outside"'))
        self.assertEqual(self.rpc["scene.layout"]("main")["name"], "Outside")
        self.rpc["project.add"]("scene", "scenes", "next")
        self.assertIn("Outside", path.read_text())
        self.rpc["editor.apply"]([dict(op="set", id="main", field="name", value="Draft")])
        with self.assertRaisesRegex(ValueError, "save or discard"):
            self.rpc["project.add"]("scene", "scenes", "third")
        self.assertEqual(self.rpc["scene.layout"]("main")["name"], "Draft")

    def test_broken_scene_keeps_the_tree(self):
        root = self.make("2d")
        (root / "scenes/main.scene.json").write_text("{")
        tree = self.rpc["project.files"]()
        self.assertIn("invalid JSON", tree["problem"])
        self.assertIn("scenes/main.scene.json", self.paths())
        shutil.rmtree(root / "scenes")

    def test_code_project(self):
        root = self.make("code")
        add = self.rpc["project.add"]
        self.assertEqual(add("script", "", "enemy")["path"], "enemy.cpp")
        with patch("arclet_studio.assets.Assets.convert", return_value=dict(warnings=[])):
            add("asset", "", source=str(PIXEL))
        self.assertEqual([e["name"] for e in json.loads((root / "assets.json").read_text())], ["hero"])
        self.assertTrue((root / "hero.png").is_file())
        with self.assertRaisesRegex(ValueError, "plain code"):
            add("scene", "", "main")


if __name__ == "__main__":
    unittest.main()
