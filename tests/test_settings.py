"""Settings of a game, and scenes of an older SDK."""
import hashlib
import json
import os
from pathlib import Path
import shutil
import tempfile
import unittest
from unittest.mock import patch

from arclet_studio import components, scenes, settings
from arclet_studio.core import Core


class SettingsTest(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.meta(id="game", name="Game", sdk="0.2.11")
        checked = patch("arclet_studio.projects.validate")
        checked.start()
        self.addCleanup(checked.stop)

    def meta(self, **data):
        (self.root / "game.json").write_text(json.dumps(data))

    def write(self, **values):
        settings.write(self.root, values)
        return json.loads((self.root / "game.json").read_text())

    def test_levels(self):
        self.assertEqual(self.write(features=dict(audio="uses"))["uses"], dict(features=["audio"]))
        made = self.write(features=dict(audio="requires", net="uses"), buttons=dict(x="uses"))
        self.assertEqual((made["uses"], made["requires"]),
                         (dict(features=["net"], buttons=["x"]), dict(buttons=["core"], features=["audio"])))
        now = settings.read(self.root)
        self.assertEqual((now["features"]["audio"], now["features"]["net"], now["features"]["sd"], now["buttons"]["x"]),
                         ("requires", "uses", "no", "uses"))

    def test_rooms_and_code(self):
        (self.root / "server").mkdir()
        (self.root / "server/a.cpp").write_text("")
        rooms = dict(max_players=4, player_create=True, relay=False, wasm=True)
        self.assertEqual(self.write(server="server/a.cpp", sessions=rooms)["sessions"], rooms)
        self.assertNotIn("sessions", self.write(server=None, sessions=None))
        before = (self.root / "game.json").read_bytes()
        for bad in (dict(sessions=rooms), dict(server="server/none.cpp"), dict(server="main.cpp"), dict(features=dict(tv="uses")),
                    dict(features=dict(audio="yes")), dict(id="other"), dict(hosts=[""]), {},
                    dict(sessions=dict(rooms, wasm=False)), dict(achievements=[dict(id="Bad id", title="A")])):
            with self.assertRaises(ValueError, msg=bad):
                settings.write(self.root, bad)
        self.assertEqual((self.root / "game.json").read_bytes(), before)

    def test_the_rest(self):
        made = self.write(display=["color"], hosts=["a.example"], ram=1000, achievements=[dict(id="one", title="One", goal=3)])
        self.assertEqual((made["display"], made["net"], made["ram"], made["name"]), (["color"], dict(hosts=["a.example"]), 1000, "Game"))
        self.assertEqual({"net", "ram", "achievements"} & self.write(hosts=[], ram=0, achievements=[]).keys(), set())


class OldSceneTest(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        env = patch.dict(os.environ, ARCLET_HOME=str(Path(temp.name) / "home"))
        env.start()
        self.addCleanup(env.stop)
        self.root = Path(temp.name) / "game"
        shutil.copytree(Path(components.__file__).parent / "templates/platformer", self.root)
        (self.root / "game.json").write_text(json.dumps(dict(id="game", sdk="0.2.11")))
        for name, extra in (("scenes/menu.scene.json", [dict(id="old1", type="Transition", scene="level1"),
                                                         dict(id="old2", type="Transition", scene="level2")]),
                            ("prefabs/coin.prefab.json", [dict(id="old3", type="Particles", event="start"), dict(id="old4", type="Life")])):
            data = json.loads((self.root / name).read_bytes())
            data["objects"][0]["components"] += extra
            (self.root / name).write_text(json.dumps(data))
        level = self.root / "scenes/level1.scene.json"
        data = json.loads(level.read_bytes())
        next(o for o in data["objects"] if o["id"] == "l1_coin1").setdefault("overrides", {})["old4"] = dict(ms=5)
        level.write_text(json.dumps(data))
        self.core = Core(lambda *_: None)
        self.addCleanup(self.core.close)
        self.core.open(self.root)
        self.rpc = self.core.methods()

    def test_an_old_guide_is_renewed(self):
        guide = self.root / "AGENTS.md"
        for known, text in ((set(), "mine"), ({hashlib.sha256(b"mine").hexdigest()}, None)):
            guide.write_text("mine")
            core = Core(lambda *_: None)
            self.addCleanup(core.close)
            with patch("arclet_studio.files.GUIDES", known):
                core.open(self.root)
            self.assertEqual(guide.read_text() == "mine", text == "mine")

    def test_an_old_scene_opens_and_is_repaired(self):
        state = self.rpc["editor.open"]()
        self.assertEqual([p["component"] for p in state["problems"] if p.get("unfit")], ["old1", "old2", "old3", "old4"])
        self.assertIn("a Button opens a scene", state["problems"][0]["reason"])
        for scene in ("menu", "level1", "coin"):
            self.rpc["scene.layout"](scene)
        with self.assertRaisesRegex(ValueError, "Transition.*and 3 more"):
            scenes.inspect(self.root)
        # Other work goes on, but nothing unfit is added.
        apply = self.rpc["editor.apply"]
        self.assertTrue(apply([dict(op="set", id="play", field="name", value="Go")])["applied"])
        for op in (dict(op="add", id="play", value=dict(type="Life")), dict(op="duplicate", id=state["problems"][0]["object"])):
            self.assertIn("unknown component", apply([op])["diagnostic"]["reason"])
        done = apply([dict(op="remove", id=f"old{i}") for i in range(1, 5)])
        self.assertTrue(done["applied"], done)
        self.assertEqual(self.rpc["editor.open"]()["problems"], [])
        self.rpc["editor.undo"]()  # and back again
        self.assertEqual(len(self.rpc["editor.open"]()["problems"]), 4)


if __name__ == "__main__":
    unittest.main()
