import json
from pathlib import Path
import shutil
import tempfile
import unittest

from arclet_studio import scenes
from arclet_studio.core import Core


class SceneTest(unittest.TestCase):
    def setUp(self):
        work = tempfile.TemporaryDirectory()
        self.addCleanup(work.cleanup)
        self.root = shutil.copytree(Path(__file__).resolve().parents[1] / "examples/orbit", Path(work.name) / "game")
        self.core = Core(lambda *_: None)
        self.addCleanup(self.core.close)
        self.core.open(self.root)
        self.rpc = self.core.methods()
        self.level = self.root / "scenes/level.scene.json"

    def test_equivalent_project_path(self):
        self.assertEqual(scenes.index(self.root / "assets" / "..").start, "menu")

    def test_move_and_rename(self):
        self.level = self.level.rename(self.level.with_name("stage.scene.json"))
        data = scenes.read(self.level)
        data["name"] = "Рівень"
        self.level.write_text(json.dumps(data))
        (self.root / "assets/badge.png").rename(self.root / "assets/icon.png")
        assets = self.root / "assets.json"
        assets.write_text(assets.read_text().replace("badge.png", "icon.png"))
        self.assertEqual(self.rpc["scene.trace"](["a", "b"]), ["menu", "level", "menu"])
        refs = self.rpc["scene.references"]
        self.assertEqual(refs("level")["location"], "scenes/stage.scene.json")
        self.assertEqual(refs("level")["uses"], ["scenes/menu.scene.json/objects/0/components/0/target"])
        self.assertEqual(refs("prize")["uses"], ["prefabs/pickup.prefab.json/objects/0/components/0/asset"])
        self.assertEqual(len(refs("menu")["uses"]), 2)
        self.assertEqual(refs("world")["uses"], ["scenes/stage.scene.json/objects/1/parent"])

    def test_invalid_graph(self):
        for old, new, reason in [
            ('"spawn"', '"enter"', "duplicate ID"),
            ('"parent": "world"', '"parent": "goal"', "cycle"),
            ('"parent": "world"', '"parent": "play"', "missing object"),
            ('"target": "menu"', '"target": "pickup"', "missing scene"),
            ('"schema": 1', '"schema": true', "unsupported schema"),
            ('"prefab": "pickup"', '"prefab": "missing"', "missing prefab"),
            ('"x": 96', '"x": 96, "x": 10', "duplicate JSON key"),
        ]:
            with self.subTest(old=old, new=new), self.assertRaisesRegex(ValueError, reason):
                source = self.level.read_text()
                self.level.write_text(source.replace(old, new))
                try:
                    scenes.index(self.root)
                finally:
                    self.level.write_text(source)

    def test_nested_prefab_cycle(self):
        path = self.root / "prefabs/pickup.prefab.json"
        data = scenes.read(path)
        data["objects"][0]["prefab"] = "other"
        path.write_text(json.dumps(data))
        data.update(id="other", objects=[dict(id="nested", name="", components=[], prefab="pickup")])
        path.with_name("other.prefab.json").write_text(json.dumps(data))
        with self.assertRaisesRegex(ValueError, "prefab nesting cycle"):
            scenes.index(self.root)

    def test_missing_file_or_incompatible_sdk(self):
        with self.assertRaisesRegex(ValueError, "in Settings, Game"):
            scenes.Index(self.root, "0.2.3")
        (self.root / "assets/badge.png").unlink()
        with self.assertRaisesRegex(ValueError, "missing or external"):
            scenes.index(self.root)

    def test_preview_before_adding_to_native_game(self):
        init = self.rpc["scene.initialize"]
        with self.assertRaises(ValueError):
            init()
        for name in ("prefabs", "scenes"):
            shutil.rmtree(self.root / name)
        (self.root / "studio.json").unlink()
        before = {p: p.read_bytes() for p in self.root.rglob("*") if p.is_file()}
        plan = init()
        self.assertFalse((self.root / "scenes").exists())
        self.assertNotIn("game.json", plan["create"])
        manifest = self.root / "game.json"
        manifest.write_bytes(before[manifest] + b"\n")
        with self.assertRaisesRegex(ValueError, "preview changed"):
            init(plan["confirm"])
        manifest.write_bytes(before[manifest])
        main = self.root / "main.cpp"
        main.write_text('// game_main()\nextern "C" int game_main(const ArcSys *sys) { return 0; }')
        with self.assertRaisesRegex(ValueError, "main.cpp: this game is made of its own code"):
            init()
        main.write_text("// game_main() is generated")
        init(plan["confirm"])
        self.assertEqual(scenes.index(self.root).start, "main")
        self.assertTrue(all(p.read_bytes() == raw for p, raw in before.items()))
        with self.assertRaises(ValueError):
            init(plan["confirm"])
