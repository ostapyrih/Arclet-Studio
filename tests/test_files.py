import json
import re
import os
from pathlib import Path
import shutil
import tempfile
import unittest
from unittest.mock import patch

import arclet_sdk as sdk
from arclet_studio import files, projects, scenes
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

        rows = [dict(version=v, installed=True, published=True, compatible=v == "0.2.11") for v in ("0.2.11", "0.2.0")]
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

    def test_move_and_remove(self):
        root = self.make("platformer")
        move, remove = self.rpc["file.move"], self.rpc["file.remove"]
        before = scenes.documents(root)
        script = next(iter(before["studio.json"]["runtime"]["scripts"]))
        picture = next(e["file"] for e in before["assets.json"] if e.get("file", "").endswith(".png"))
        self.rpc["project.add"]("folder", "scripts", "actors")
        self.rpc["project.add"]("header", "", "common")
        self.assertIn("#pragma once", (root / "common.h").read_text())
        moved = "scripts/actors/" + script.split("/")[-1]
        move(script, moved)
        move(picture, "assets/renamed.png")
        move("assets", "art")  # a whole folder
        after = scenes.documents(root)
        self.assertIn(moved, after["studio.json"]["runtime"]["scripts"])
        self.assertNotIn(script, json.dumps(after))
        self.assertIn("art/renamed.png", [e.get("file") for e in after["assets.json"]])
        self.assertEqual(scenes.use(root), ("scenes", None))
        kept = {p: p.read_bytes() for p in root.rglob("*") if p.is_file()}
        start = self.rpc["project.files"]()["start"]
        for bad in (lambda: remove(moved), lambda: remove("art"), lambda: remove(f"scenes/{start}.scene.json"),
                    lambda: remove("game.json"), lambda: move("game.json", "x.json"), lambda: move(moved, "main.cpp"),
                    lambda: move(moved, "../out.cpp"), lambda: move(moved, "scripts/x.txt"), lambda: move("art", "art/in"),
                    lambda: move(f"scenes/{start}.scene.json", f"{start}.scene.json"), lambda: move("art", "build"),
                    lambda: remove("../home"), lambda: remove("")):
            with self.assertRaises(ValueError):
                bad()
            self.assertEqual({p: p.read_bytes() for p in root.rglob("*") if p.is_file()}, kept)
        with self.assertRaisesRegex(ValueError, "used by .+ in .+"):
            remove("art/renamed.png")
        with self.assertRaisesRegex(ValueError, "used by .+ in .+"):
            remove(moved)
        with self.assertRaisesRegex(ValueError, "the game starts with"):
            remove(f"scenes/{start}.scene.json")
        self.rpc["project.add"]("script", "scripts", "unused")
        self.assertIn("scripts/unused.cpp", scenes.documents(root)["studio.json"]["runtime"]["scripts"])
        gone = remove("scripts/unused.cpp")
        self.assertNotIn("scripts/unused.cpp", scenes.documents(root)["studio.json"]["runtime"]["scripts"])
        restore = self.rpc["file.restore"]
        self.assertEqual(restore(gone["trash"]), dict(path="scripts/unused.cpp"))
        self.assertIn("scripts/unused.cpp", scenes.documents(root)["studio.json"]["runtime"]["scripts"])
        for bad in (gone["trash"], "..", "", "../x"):
            with self.assertRaises(ValueError):
                restore(bad)
        gone = remove("common.h")
        self.assertNotIn("common.h", self.paths())
        (root / "common.h").write_text("mine")
        with self.assertRaisesRegex(ValueError, "already exists"):
            restore(gone["trash"])
        self.assertEqual((root / "common.h").read_text(), "mine")

    def test_remove_an_asset_with_its_file(self):
        root = self.make("platformer")

        def put(name, stem):
            """An asset as an import makes it, without the converter of the SDK."""
            shutil.copy(PIXEL, root / f"assets/{stem}.png")
            for file, change in (("assets.json", lambda d: d.append(dict(d[0], type="image", name=name, file=f"assets/{stem}.png"))),
                                 ("studio.json", lambda d: d["assets"].update({stem + "_id": name}))):
                data = json.loads((root / file).read_text())
                change(data)
                (root / file).write_text(json.dumps(data))
        put("spare", "spare")
        self.assertEqual(scenes.use(root), ("scenes", None))
        before = scenes.documents(root)
        gone = self.rpc["file.remove"]("assets/spare.png")
        after = scenes.documents(root)
        self.assertNotIn("spare", [e["name"] for e in after["assets.json"]])
        self.assertNotIn("spare_id", after["studio.json"]["assets"])
        self.assertEqual(scenes.use(root), ("scenes", None))
        self.rpc["file.restore"](gone["trash"])
        self.assertEqual(scenes.documents(root), before)
        # Something else is called that now: the file comes back alone.
        gone = self.rpc["file.remove"]("assets/spare.png")
        put("spare", "other")
        self.rpc["file.restore"](gone["trash"])
        self.assertTrue((root / "assets/spare.png").is_file())
        self.assertEqual([e["file"] for e in scenes.documents(root)["assets.json"] if e["name"] == "spare"], ["assets/other.png"])

    def test_remove_a_prefab(self):
        root = self.make("platformer")
        before = self.rpc["scene.layout"]("level1")["objects"]
        gone = self.rpc["file.remove"]("prefabs/coin.prefab.json")
        self.assertNotIn("prefabs/coin.prefab.json", self.paths())
        after = self.rpc["scene.layout"]("level1")["objects"]
        self.assertEqual(after, [dict(o, prefab=None) if o["prefab"] == "coin" else o
                                 for o in before])
        self.rpc["file.restore"](gone["trash"])
        self.assertIn("prefabs/coin.prefab.json", self.paths())
        spawner = dict(type="Event", when="start", do=[dict(do="spawn", prefab="coin")])
        self.rpc["editor.open"]()
        made = self.rpc["editor.apply"]([dict(op="add", id="l1_door", value=spawner)])
        self.assertTrue(made["applied"], made)
        self.rpc["editor.save"]()
        with self.assertRaisesRegex(ValueError, "used by .+ in .+"):
            self.rpc["file.remove"]("prefabs/coin.prefab.json")

    def test_history_of_files(self):
        root = self.make("platformer")
        undo, redo = self.rpc["editor.undo"], self.rpc["editor.redo"]
        # Files come back byte for byte. JSON that Studio writes always has \n, even after a checkout with \r\n.
        body = lambda p: p.read_bytes().replace(b"\r\n", b"\n") if p.suffix == ".json" else p.read_bytes()
        every = lambda: {p.relative_to(root).as_posix(): body(p) for p in root.rglob("*") if p.is_file()}
        # An instance taken apart again gets new IDs.
        same = lambda files: {n: re.sub(rb"id_[0-9a-f]{32}", b"id", b) for n, b in files.items()}
        (root / "notes.txt").write_text("mine")
        self.rpc["editor.open"]()
        self.assertTrue(self.rpc["editor.apply"]([dict(op="set", id="level1", field="name", value="One")])["applied"])
        self.rpc["editor.save"]()
        states = [every()]
        self.rpc["file.remove"](["prefabs/coin.prefab.json", "notes.txt"])
        states.append(every())
        self.rpc["file.move"]("scripts/player.cpp", "scripts/hero.cpp")
        states.append(every())
        made = self.rpc["file.duplicate"](["scripts/hero.cpp", "scenes/level1.scene.json"])["path"]
        self.assertEqual(made[0], "scripts/hero_2.cpp")
        self.assertIn("game_scripts::Player_2", (root / made[0]).read_text())
        self.assertEqual(scenes.use(root), ("scenes", None))
        states.append(every())
        self.assertEqual(self.rpc["project.files"]()["undo"], 4)
        for before, action in ((2, "remove"), (1, "move"), (0, "restore")):
            self.assertEqual(undo()["file"]["action"], action)
            self.assertEqual(every(), states[before])
        self.assertEqual(self.rpc["editor.open"]()["files"]["scenes/level1.scene.json"]["name"], "One")
        for after in (1, 2, 3):
            redo()
            self.assertEqual(same(every()), same(states[after]))
        for _ in range(3):
            undo()
        self.assertNotIn("file", undo())  # and the edit of the scene before them
        self.assertNotEqual(self.rpc["editor.open"]()["files"]["scenes/level1.scene.json"]["name"], "One")

    def test_write_over_what_was_read(self):
        """A save never replaces a version its author has not seen."""
        root, path = self.make("platformer"), "scripts/player.cpp"
        file = root / path
        old = file.read_text(encoding="utf-8")
        file.write_bytes(b"// agent\n")
        with self.assertRaisesRegex(ValueError, "was changed outside"):
            self.rpc["file.write"](path, "// mine\n", was=old)
        self.assertEqual(file.read_text(encoding="utf-8"), "// agent\n")
        self.rpc["file.write"](path, "// mine\n", was="// agent\n")
        file.write_bytes(b"\xef\xbb\xbf// bom\n")
        self.rpc["file.write"](path, "// mine\n", was="// bom\n")
        with self.assertRaisesRegex(ValueError, "already exists"):
            self.rpc["file.write"](path, "// new\n", create=True)
        file.unlink()
        with self.assertRaisesRegex(ValueError, "was deleted outside"):
            self.rpc["file.write"](path, "// mine\n", was="// mine\n")
        self.assertFalse(file.exists())
        self.rpc["file.write"](path, "// mine\n", create=True)
        self.assertEqual(file.read_text(encoding="utf-8"), "// mine\n")

    def test_history_without_scenes(self):
        root = self.make("code")
        self.rpc["project.add"]("folder", "", "src")
        (root / "a.h").write_text("a")
        (root / "b.h").write_text("b")
        self.rpc["file.move"](["a.h", "b.h"], ["src/a.h", "src/b.h"])
        self.assertEqual(self.rpc["file.duplicate"]("src/a.h")["path"], ["src/a_2.h"])
        self.rpc["editor.undo"]()
        self.assertEqual(self.rpc["editor.undo"]()["file"], dict(action="move", path=["a.h", "b.h"], **{"from": ["src/a.h", "src/b.h"]}))
        self.assertTrue((root / "a.h").is_file() and (root / "b.h").is_file())
        with self.assertRaises(ValueError):
            self.rpc["editor.undo"]()
        for bad in (([], []), (["a.h"], ["c.h", "d.h"]), (["a.h", "b.h"], ["c.h", "C.h"]), ("a.h", ["c.h"])):
            with self.assertRaises(ValueError):
                self.rpc["file.move"](*bad)

    def test_duplicate_an_asset(self):
        root = self.make("platformer")
        entry = scenes.documents(root)["assets.json"][0]
        made = self.rpc["file.duplicate"](entry["file"])["path"][0]
        after = scenes.documents(root)
        copy = next(e for e in after["assets.json"] if e["file"] == made)
        self.assertEqual({**copy, "name": "", "file": ""}, {**entry, "name": "", "file": ""})
        self.assertIn(copy["name"], after["studio.json"]["assets"].values())
        with self.assertRaises(ValueError):
            self.rpc["file.duplicate"]("scenes")

    def test_search(self):
        root = self.make("platformer")
        (root / "notes.txt").write_text("one\n  Find ME here\n")
        (root / "bad.txt").write_bytes(b"\xff find me")
        found = self.rpc["project.search"]("find me")
        self.assertEqual(found, dict(lines=[dict(path="notes.txt", line=2, text="Find ME here")], more=False))
        self.assertTrue(self.rpc["project.search"]("slime")["lines"])  # an object, not its JSON
        self.assertFalse([l for l in self.rpc["project.search"]("components")["lines"] if l["path"].endswith(".json")])
        self.assertFalse([e for e in self.rpc["project.files"]()["entries"] if e["path"] in files.FIXED])
        for bad in ("", " x ", "a\nb", None):
            with self.assertRaises(ValueError):
                self.rpc["project.search"](bad)

    def test_templates(self):
        for template in projects.TEMPLATES:
            display = ["color" if template == "3d" else "mono"]
            root = self.make(template, "game-" + template, display=display)
            meta = json.loads((root / "game.json").read_text())
            self.assertEqual((meta["id"], meta["display"]), (root.name, display))
            self.assertEqual("3d" in meta.get("requires", {}).get("features", []), template == "3d")
            tree = self.rpc["project.files"]()
            self.assertEqual(tree["scenes"], template != "code")
            self.assertNotIn("problem", tree)
            self.assertEqual((root / "main.cpp").exists(), template == "code")
            if template != "code":
                self.assertTrue(self.rpc["scene.layout"](tree["start"])["objects"])
        self.assertFalse(list(self.home.glob(".arclet-new-*")))
        for bad in (dict(template="4d"), dict(template="3d", display=["mono"]), dict(template="2d", sdk="0.2.0"), dict(template="2d", display=[]),
                    dict(template="2d", display=["vga"]), dict(template="2d", name="Bad Name")):
            with self.assertRaises(ValueError):
                self.make(**dict(dict(name="other"), **bad))
        self.assertFalse((self.home / "other").exists())

    def test_layout(self):
        self.make("platformer")
        rows = {o["id"]: o for o in self.rpc["scene.layout"]("level1")["objects"]}
        self.assertEqual(rows["l1_coin1"]["sprites"], [dict(asset="coin_art", x=64, y=30, frame=0, flip=False)])
        self.assertEqual((rows["l1_hero"]["scripts"], rows["l1_coin1"]["prefab"]),
                         (["scripts/player.cpp"], "coin"))
        self.assertTrue(rows["l1_ground"]["tiles"][0]["solid"])
        self.assertEqual((rows["l1_hills"]["layer"]["order"], rows["l1_hills"]["shapes"][0]["form"]), (-10, "circle"))
        self.assertEqual(rows["l1_sky"]["marks"], ["Fade"])
        self.assertEqual(rows["l1_counter"]["texts"][0]["uk"], "МОНЕТИ 0")
        self.assertEqual((rows["l1_door"]["marks"], rows["l1_counter"]["anchor"]), ([], "top-left"))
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
