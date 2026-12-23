"""Editing levels, prefabs and running values in the platformer template."""
import json
import os
from pathlib import Path
import shutil
import struct
import tempfile
import unittest
from unittest.mock import patch

from arclet_studio import components, play, scenes, supported
from arclet_studio.core import Core


class LevelTest(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        env = patch.dict(os.environ, ARCLET_HOME=str(Path(temp.name) / "home"))
        env.start()
        self.addCleanup(env.stop)
        self.root = Path(temp.name) / "game"
        shutil.copytree(Path(components.__file__).parent / "templates/platformer", self.root)
        self.script()
        (self.root / "game.json").write_text(json.dumps(dict(id="game", sdk="0.2.10")))
        self.core = Core(lambda *_: None)
        self.addCleanup(self.core.close)
        self.core.open(self.root)
        self.rpc = self.core.methods()

    def script(self):
        """The coin also has a script with a value of its own."""
        (self.root / "scripts/coin.cpp").write_text("// fixture")
        def change(name, edit):
            path = self.root / name
            data = json.loads(path.read_bytes())
            edit(data)
            path.write_text(json.dumps(data))
        change("studio.json", lambda d: d["runtime"]["scripts"].update({"scripts/coin.cpp": dict(type="Coin", fields=dict(worth="int"))}))
        change("prefabs/coin.prefab.json", lambda d: d["objects"][0]["components"].append(
            dict(id="coin_script", type="Script", source="scripts/coin.cpp", values=dict(worth=1))))
        change("scenes/level1.scene.json", lambda d: next(o for o in d["objects"] if o["id"] == "l1_coin4").update(
            overrides=dict(coin_script=dict(worth=5))))

    def do(self, *ops, refused=None):
        result = self.rpc["editor.apply"](list(ops))
        if refused:
            self.assertFalse(result["applied"])
            self.assertIn(refused, result["diagnostic"]["reason"])
        else:
            self.assertTrue(result["applied"], result.get("diagnostic"))
        return result

    def files(self):
        return self.rpc["editor.open"]()["files"]

    def object(self, ident, path="scenes/level1.scene.json"):
        return next(o for o in self.files()[path]["objects"] if o["id"] == ident)

    def part(self, ident, kind, path="scenes/level1.scene.json"):
        return next(c for c in self.object(ident, path)["components"] if c["type"] == kind)

    def test_new_components_have_usual_values(self):
        self.do(dict(op="add", id="level1", value=dict(id="box", components=[dict(type="Box"), dict(type="Position2D", x=4)])),
                dict(op="add", id="box", value=dict(type="Script", source="scripts/player.cpp", values=dict(speed=3))),
                dict(op="add", id="box", value=dict(type="Animation", clips=[dict(name="a", asset="hero_art")])))
        self.assertEqual(self.part("box", "Position2D")["y"], 0)
        self.assertEqual(self.part("box", "Script")["values"], dict(speed=3, jump=0, jump_sound=None))
        self.assertEqual(self.part("box", "Animation")["clips"][0]["frames"], [0])
        for value, reason in ((dict(type="Box"), "only one Box"), (dict(type="Sprite", asset="coin_art"), "only one of"),
                              (dict(type="Light"), "unknown"), (dict(type="Background"), "only one Background"),
                              (dict(type="Event", do=[dict(do="play", asset="hero_art")]), "expected sample"),
                              (dict(type="Event", do=[dict(do="play")]), "choose an asset")):
            self.do(dict(op="add", id="box", value=value), refused=reason)

    def test_usual_values(self):
        self.do(dict(op="add", id="l1_hero", value=dict(id="beep", type="Event", do=[dict(do="play", asset="coin_ring")])))
        self.assertEqual({k: v for k, v in self.part("l1_hero", "Event").items() if k not in ("id", "type", "do")},
                         dict(when="start", tag="", button=None, time=1000, value=None, test="at-least", amount=1))
        self.do(dict(op="set", id="beep", field="do", value=[dict(do="play", asset="coin_ring", pan=101)]), refused="-100 to 100")

    def test_graphics(self):
        self.do(dict(op="add", id="level1", value=dict(id="sun", components=[dict(type="Shape", form="circle"), dict(type="Layer"),
                                                                             dict(type="Particles"), dict(type="Particles")])))
        self.assertEqual((self.part("sun", "Shape")["fill"], self.part("sun", "Layer")["move_x"]), (True, 100))
        for value, reason in ((dict(type="Sprite", asset="coin_art"), "only one of"), (dict(type="Background"), "only one Background"),
                              (dict(type="Fade"), "only one Fade"), (dict(type="Layer"), "only one Layer"),
                              (dict(type="Particles", count=65), "1 to 64")):
            self.do(dict(op="add", id="sun", value=value), refused=reason)
        self.do(dict(op="set", id=self.part("l1_door", "Sprite")["id"], field="frame", value=1), refused="1 frames")

    def test_movement(self):
        self.do(dict(op="add", id="level1", value=dict(id="ball", components=[dict(type="Box"), dict(type="Body"), dict(type="Event")])))
        self.assertEqual((self.part("ball", "Body")["gravity"], self.part("ball", "Box")["tag"]), (600, ""))
        ball = self.part("ball", "Box")["id"]
        spawn = lambda prefab, when="every": dict(type="Event", when=when, do=[dict(do="spawn", prefab=prefab)])
        for op, reason in ((dict(op="add", id="ball", value=dict(type="Path")), "only one of Body and Path"),
                           (dict(op="remove", id=ball), "needs a Box"),
                           (dict(op="set", id=ball, field="tag", value="two words"), "Latin"),
                           (dict(op="add", id="ball", value=spawn("nobody")), "missing prefab")):
            self.do(op, refused=reason)
        self.do(dict(op="add", id="ball", value=spawn("coin")),
                dict(op="add", id="ball", value=spawn("coin", "touch")),
                dict(op="add", id="coin", value=dict(id="ring", components=[])), refused="a prefab of one object")
        tiles = self.part("l1_ground", "Tiles")["id"]
        self.do(dict(op="set", id=tiles, field="moving", value=[dict(tile=3, count=2, ms=100)]))
        self.do(dict(op="set", id=tiles, field="moving", value=[dict(tile=4, count=2, ms=100)]), refused="5 tiles")

    def test_numbers(self):
        self.do(dict(op="value", id="keys", value=dict(start=1, save=True)),
                dict(op="add", id="l1_door", value=dict(id="locked", type="Event", value="keys", do=[dict(do="add", value="keys")])),
                dict(op="add", id="l1_coin1", value=dict(type="Text", text="{keys} of 3")))
        self.assertEqual(self.do(dict(op="value", id="keys", renamed="gems", value=dict(start=2, save=False)))["ids"], ["gems"])
        self.assertEqual((self.part("l1_door", "Event"), self.part("l1_coin1", "Text")["text"]),
                         (dict(self.part("l1_door", "Event"), value="gems", do=[dict(do="add", value="gems")]), "{gems} of 3"))
        self.assertEqual(self.files()["studio.json"]["runtime"]["values"]["gems"], dict(start=2, save=False))
        self.do(dict(op="value", id="gems", value=None), refused="use this number")
        self.do(dict(op="remove", id="locked"), dict(op="value", id="gems", value=None))
        self.do(dict(op="value", id="bad", value=dict(start="1", save=False)), refused="whole number")
        bad = [dict(do="add", value="none")]
        self.do(dict(op="set", id="coin_body_taken", field="do", value=bad), refused="no number none")
        self.do(dict(op="override", id="l1_coin1", component="coin_body_taken", field="do", value=bad), refused="no number none")

    def test_copy_several(self):
        self.do(self.watched())
        ids = self.do(dict(op="copy", id="l1_door", ids=["l1_hero", "l1_coin1"], scene="level2"))["ids"][0]
        level = "scenes/level2.scene.json"
        self.assertEqual(self.part(ids[0], "Event", level)["do"][0]["object"], ids[1])
        self.assertEqual(self.object(ids[2], level)["prefab"], "coin")
        self.do(dict(op="copy", id="l1_door", scene="level2"), refused="choose an object")
        self.do(dict(op="prefab", id="l1_door", prefab="door"), refused="outside the prefab")
        ids = self.do(dict(op="duplicate", id="l1_coin1", ids=["l1_coin2"]))["ids"][0]
        self.assertEqual(len(ids), 2)

    @staticmethod
    def watched():
        """The door does something to the hero."""
        return dict(op="add", id="l1_door", value=dict(type="Event", do=[dict(do="hide", who="object", object="l1_hero")]))

    def test_what_a_game_cannot_start_with(self):
        problems = lambda: [p["reason"] for p in self.rpc["editor.open"]()["problems"]]
        self.assertEqual(problems(), [])
        event = lambda *acts, **more: dict(op="add", id="l1_sky", value=dict(type="Event", do=list(acts), **more))
        self.do(event(when="touch"), event(when="press"), event(when="wall"), event(when="button"), event(when="number"),
                event(dict(do="hide", who="other")), event(dict(do="burst")), event(dict(do="camera")), event(dict(do="call", name="x")),
                event(dict(do="enable", component="Body")), event(dict(do="burst", who="object", object="l1_coin1")),
                event(dict(do="call", name="x", who="object", object="l1_door")))
        found = problems()
        self.assertEqual(len(found), 10)
        for part, reason in zip(("Box", "Button", "Body", "a button", "a number", "only a touch", "no Particles", "no Camera", "no Script",
                                 "no Body"), found):
            self.assertIn(part, reason)
        for op, reason in ((event(dict(do="fly")), "expected do"), (event(dict(do="hide", x=1)), "hide has no x"),
                           (event(dict(do="add", value="coins", who="self")), "add has no who"), (event(dict(do="spawn")), "choose a prefab"),
                           (event(dict(do="hide", who="object")), "choose an object")):
            self.do(op, refused=reason)

    def test_components_that_are_off_and_several_scripts(self):
        self.do(dict(op="set", id="l1_door_sprite", field="enabled", value=False))
        row = next(o for o in self.rpc["scene.layout"]("level1")["objects"] if o["id"] == "l1_door")
        self.assertEqual(row["sprites"], [])
        self.do(dict(op="add", id="l1_door", value=dict(type="Script", source="scripts/player.cpp")))
        self.do(dict(op="add", id="l1_door", value=dict(type="Script", source="scripts/player.cpp")), refused="already has this script")

    def test_cameras(self):
        eye = dict(type="Camera", object=None, first=True)
        self.do(dict(op="add", id="level1", value=dict(id="far", components=[eye])))
        self.assertEqual([c["id"] for c in self.rpc["scene.layout"]("level1")["cameras"]], ["l1_camera", "far"])
        self.do(dict(op="set", id="l1_camera_camera", field="first", value=True), refused="only one camera is the first")

    def test_checks(self):
        clips = self.part("l1_hero", "Animation")["clips"]
        self.do(dict(op="set", id="l1_hero_animation", field="clips", value=[dict(clips[0], frames=[99])]), refused="frames")
        self.do(dict(op="set", id="l1_hero_animation", field="clips", value=[dict(clips[0], next="gone")]), refused="no clip")
        self.do(dict(op="remove", id="l1_hero_box"), refused="needs a Box")
        self.do(self.watched())
        self.do(dict(op="remove", id="l1_hero"), refused="missing object")

    def test_paint(self):
        tiles = self.part("l1_ground", "Tiles")
        ident, first = tiles["id"], components.cells(tiles["rows"])
        width, height, _ = components.sheet(self.root / "assets/tiles.png",
                                            next(e for e in self.files()["assets.json"] if e["name"] == "tiles"))
        self.do(dict(op="paint", id=ident, cells=[[-2, -1, 1], [0, 0, 1]]))
        grown = components.cells(self.part("l1_ground", "Tiles")["rows"])
        self.assertEqual((grown[0][0], grown[1][2]), (1, 1))
        self.assertEqual(grown[-1][2:], first[-1])
        spot = self.part("l1_ground", "Position2D")
        self.assertEqual((spot["x"], spot["y"]), (-2 * width, -height))
        self.do(dict(op="paint", id=ident, cells=[[-5, 0, -1], [9999, 0, -1]]))  # erasing outside does nothing
        self.assertEqual(components.cells(self.part("l1_ground", "Tiles")["rows"]), grown)
        self.do(dict(op="paint", id=ident, cells=[[0, 0, 200]]), refused="tiles")
        self.do(dict(op="paint", id=ident, cells=[[5000, 0, 1]]), refused="at most")
        self.rpc["editor.undo"]()
        self.assertEqual(components.cells(self.part("l1_ground", "Tiles")["rows"]), first)

    def test_prefab_instances(self):
        script = self.part("coin_body", "Script", "prefabs/coin.prefab.json")["id"]
        coin = dict(id="l1_coin1", component=script, field="worth")
        self.do(dict(op="override", value=7, **coin))
        self.assertEqual(self.object("l1_coin1")["overrides"], {script: dict(worth=7)})
        self.do(dict(op="override", value="much", **coin), refused="whole number")
        self.do(dict(op="reset", id="l1_coin1"))
        self.assertNotIn("overrides", self.object("l1_coin1"))
        self.do(dict(op="override", value=7, **coin), dict(op="promote", id="l1_coin1"))
        self.assertEqual(self.part("coin_body", "Script", "prefabs/coin.prefab.json")["values"]["worth"], 7)
        self.assertNotIn("overrides", self.object("l1_coin1"))
        self.assertIn("overrides", self.object("l1_coin4"))  # its own value stays
        self.do(dict(op="fields", id="Coin", source="scripts/coin.cpp", fields={}))
        self.assertNotIn("overrides", self.object("l1_coin4"))

    def test_make_a_prefab(self):
        before = self.rpc["scene.layout"]("level1")["objects"]
        self.do(dict(op="add", id="level1", value=dict(id="hat", parent="l1_hero", components=[dict(type="Sprite", asset="coin_art")])),
                dict(op="prefab", id="l1_hero", prefab="player", name="Player"))
        made = self.files()["prefabs/player.prefab.json"]
        self.assertEqual(len(made["objects"]), 2)
        self.assertEqual(made["objects"][1]["parent"], made["objects"][0]["id"])
        hero = self.object("l1_hero")
        self.assertEqual((hero["prefab"], [c["type"] for c in hero["components"]]), ("player", ["Position2D"]))
        after = {o["id"]: o for o in self.rpc["scene.layout"]("level1")["objects"]}
        self.assertNotIn("hat", after)
        old = next(o for o in before if o["id"] == "l1_hero")
        self.assertEqual(after["l1_hero"]["sprites"][0], old["sprites"][0])
        copy = self.do(dict(op="duplicate", id="l1_hero"))["ids"][0]
        self.assertEqual(self.object(copy)["prefab"], "player")
        self.do(dict(op="prefab", id="l1_camera", prefab="view"), refused="belongs to a scene")

    def test_unpack(self):
        looks = lambda: [{k: v for k, v in o.items() if k not in ("id", "prefab", "scripts", "depth")}
                         for o in self.rpc["scene.layout"]("level1")["objects"]]
        plain = looks()
        coin = next(c for c in self.files()["prefabs/coin.prefab.json"]["objects"][0]["components"] if c["type"] == "Script")
        self.do(dict(op="override", id="l1_coin1", component=coin["id"], field="worth", value=9),
                dict(op="unpack", id="l1_coin1"))
        mine = self.object("l1_coin1")
        self.assertFalse({"prefab", "overrides"} & mine.keys())
        self.assertEqual(next(c for c in mine["components"] if c["type"] == "Script")["values"]["worth"], 9)
        self.do(dict(op="unpack", id="l1_coin1"), refused="not an instance")
        self.assertEqual(looks(), plain)
        # A prefab and back: the children, their links and the picture stay.
        self.do(dict(op="add", id="level1", value=dict(id="hat", parent="l1_hero", components=[
                    dict(type="Position2D", x=3, y=-4), dict(type="Sprite", asset="coin_art")])))
        before = looks()
        self.do(dict(op="prefab", id="l1_hero", prefab="player"))
        # The first object of the prefab is moved while a child of the instance stands in the scene.
        root = self.files()["prefabs/player.prefab.json"]["objects"][0]["id"]
        self.do(dict(op="add", id=root, value=dict(type="Position2D", x=5, y=6)),
                dict(op="add", id="level1", value=dict(id="tail", name="Tail", parent="l1_hero",
                                                       components=[dict(type="Shape")])))
        tail = next(o for o in self.rpc["scene.layout"]("level1")["objects"] if o["id"] == "tail")
        self.do(dict(op="unpack", id="l1_hero"))
        rows = {o["id"]: o for o in self.rpc["scene.layout"]("level1")["objects"]}
        self.assertEqual((rows["tail"]["x"], rows["tail"]["y"]), (tail["x"], tail["y"]))
        hero = next(o for o in before if o["name"] == rows["l1_hero"]["name"])
        self.assertEqual((rows["l1_hero"]["x"], rows["l1_hero"]["y"]), (hero["x"] + 5, hero["y"] + 6))
        hat = [o for o in rows.values() if o["depth"] == 1 and o["id"] != "tail" and o["sprites"]]
        self.assertEqual([(o["x"], o["y"]) for o in hat], [(hero["x"] + 8, hero["y"] + 2)])

    def test_hidden_links_follow_copies(self):
        self.do(self.watched())
        ident = self.do(dict(op="duplicate", id="l1_door"))["ids"][0]
        self.assertEqual(self.part(ident, "Event")["do"][0]["object"], "l1_hero")

    def test_running_values(self):
        path = self.root.parent / "play"
        path.write_bytes(bytes(play.SIZE))
        live = play.Live(path)
        self.assertIsNone(live.state()["scene"])
        shown = json.dumps(dict(scene="level1", carry=0, camera=[0, 0], objects=[
            dict(slot=3, id="l1_hero", x=12, y=44, state=0, visible=True, copy=False, clip="still", frame=0, values=dict(speed=2)),
            dict(slot=4, id="l1_coin1", x=64, y=30, state=0, visible=True, copy=False, clip="spin", frame=0, values=dict(worth=1)),
        ])).encode()
        with path.open("r+b") as file:
            file.seek(play.SEQUENCE)
            file.write(struct.pack("=III", 1, 0, len(shown)))
            file.seek(play.HEAD + 16 * play.ROW + play.SLOT)
            file.write(shown)
        changes = play.Changes()
        for slot, field, value in ((3, "x", 30), (3, "speed", 4), (3, "speed", 5), (4, "worth", 9), (4, "visible", False)):
            changes.add(live.change(slot, field, value))
        with self.assertRaises(ValueError):
            live.change(3, "speed", True)
        with self.assertRaises(ValueError):
            live.change(9, "x", 1)
        with self.assertRaisesRegex(ValueError, "first"):
            live.control("step")
        live.control("pause")
        self.assertTrue(live.state()["paused"])
        self.assertEqual([r["value"] for r in changes.rows], [30, 5, 9, False])
        self.core.played = changes
        self.assertTrue(self.rpc["play.keep"]([0, 2])["applied"])
        self.assertEqual(self.part("l1_hero", "Position2D")["x"], 30)
        self.assertEqual(self.part("l1_hero", "Script")["values"]["speed"], 60)
        self.assertEqual(list(self.object("l1_coin1")["overrides"].values()), [dict(worth=9)])
        self.assertEqual(len(self.rpc["play.changes"]()), 2)
        self.rpc["play.keep"]()
        self.assertFalse(self.object("l1_coin1")["visible"])
        with self.assertRaisesRegex(ValueError, "nothing"):
            self.rpc["play.keep"]()

    def test_catalog_is_complete(self):
        found = self.rpc["scene.components"]()
        self.assertTrue(found["components"]["Camera"]["scene"] and found["components"]["Event"]["several"] and "spawn" in found["actions"])
        json.dumps(found)
        self.assertEqual([supported(pin) for pin in ("0.2.11", "0.2.10", "0.2.5", "0.2", None)], [True, True, False, False, False])


if __name__ == "__main__":
    unittest.main()
