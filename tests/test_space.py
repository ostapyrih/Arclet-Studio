"""3D scenes: the template, places inside places, models with their materials, and what is refused.

Set ARCLET_TEST_SDK to an SDK root for the parts that convert models."""
import base64
import json
import os
from pathlib import Path
import shutil
import struct
import tempfile
import unittest
from unittest.mock import patch

import arclet_sdk as sdk
from arclet_studio import components, play, scenes, space
from arclet_studio.core import Core

TEMPLATE = Path(components.__file__).parent / "templates/3d"
SCENE = "scenes/island.scene.json"


class PlacesTest(unittest.TestCase):
    def test_relative_undoes_nested(self):
        for outer in ((10, -20, 30, 90, 0, 0), (0, 0, 0, 30, 20, 10), (5, 5, 5, -170, -60, 45)):
            for world in ((100, 0, 0, 0, 0, 0), (-7, 80, 33, 45, 30, -20)):
                back = space.nested(outer, space.relative(outer, world))
                for a, b in zip(back[:3], world[:3]):
                    self.assertLessEqual(abs(a - b), 2)
                for got, wanted in zip(space.rotation(*back[3:]), space.rotation(*world[3:])):
                    for a, b in zip(got, wanted):
                        self.assertAlmostEqual(a, b, delta=.06)

    def test_material_library(self):
        with tempfile.TemporaryDirectory() as work:
            root = Path(work)
            (root / "in").mkdir()
            (root / "secret.png").write_bytes(b"")
            (root / "in/wood 1.png").write_bytes(b"")
            (root / "in/box.obj").write_text("mtllib box.mtl\nmtllib ../out.mtl\nv 0 0 0\nv 4 0 0\nv 0 2 0\nusemtl Wood\nf 1 2 3\n"
                                             "usemtl Glass\nf 1 2 3\n")
            (root / "in/box.mtl").write_text("newmtl Wood\nKd 1 0.5 0\nmap_Kd -s 1 1 1 wood 1.png\nnewmtl Glass\nKd 1 1 1\nd 0.5\n"
                                             "map_Kd ../secret.png\n")
            self.assertEqual(space.library(root / "in/box.obj"), {
                "Wood": {"color": "#ff8000", "texture": root / "in/wood 1.png"}, "Glass": {"alpha": 128}})
            found = space.read(root / "in/box.obj")
            self.assertEqual((found["materials"], found["size"]), (["Wood", "Glass"], 4))
            self.assertEqual(space.fitting(4), 8)


class SpaceTest(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.home = Path(temp.name).resolve()
        patches = [patch.dict(os.environ, ARCLET_HOME=str(self.home / "home"))]
        if os.environ.get("ARCLET_TEST_SDK"):
            patches.append(patch.object(sdk, "sdk_root", return_value=Path(os.environ["ARCLET_TEST_SDK"])))
        for target in patches:
            target.start()
            self.addCleanup(target.stop)
        self.root = self.home / "game"
        shutil.copytree(TEMPLATE, self.root)
        (self.root / "game.json").write_text(json.dumps(dict(id="game", sdk="0.2.10")))
        self.core = Core(lambda *_: None)
        self.addCleanup(self.core.close)
        self.core.open(self.root)
        self.rpc = self.core.methods()

    def do(self, *ops, refused=None):
        result = self.rpc["editor.apply"](list(ops))
        if refused:
            self.assertFalse(result["applied"])
            self.assertIn(refused, result["diagnostic"]["reason"])
        else:
            self.assertTrue(result["applied"], result.get("diagnostic"))
        return result

    def row(self, ident):
        return next(o for o in self.rpc["scene.layout"]("island")["objects"] if o["id"] == ident)

    def test_layout(self):
        layout = self.rpc["scene.layout"]("island")
        self.assertEqual(layout["camera"]["object"], "robot")
        self.assertEqual(list(layout["camera"]["place"]), [0, 52, -92, 0, -20, 0])
        self.assertEqual(layout["light"]["shadow"], "map")
        gem = self.row("gem2")
        self.assertEqual(gem["models"], [dict(asset="gem_art", place=(40, 28, 20, 0, 0, 0), scale=100, shadow=True)])
        self.assertEqual(gem["blocks"][0]["height"], 12)
        self.assertIsNone(self.row("score")["place"])

    def test_parents(self):
        """An object stays where it is when its parent changes, and moves with it later."""
        spot = next(c["id"] for o in self.rpc["editor.open"]()["files"][SCENE]["objects"] if o["id"] == "crate1"
                    for c in o["components"] if c["type"] == "Position3D")
        self.do(dict(op="set", id=spot, field="yaw", value=90))
        before = self.row("gem2")["place"]
        self.do(dict(op="move", id="gem2", parent="crate1"))
        self.assertEqual(self.row("gem2")["place"], before)
        self.do(dict(op="set", id=spot, field="x", value=140))
        self.assertEqual(self.row("gem2")["place"][0], before[0] + 100)
        self.do(dict(op="move", id="gem2", parent=None))
        self.assertEqual(self.row("gem2")["place"][0], before[0] + 100)

    def test_refused(self):
        self.do(dict(op="add", id="robot", value=dict(type="Sprite", asset=None)), refused="choose an asset")
        self.do(dict(op="add", id="robot", value=dict(type="Box")), refused="this one is in 3D")
        self.do(dict(op="add", id="score", value=dict(type="Spin")), refused="add a Position3D first")
        self.do(dict(op="add", id="sun", value=dict(type="Light3D")), refused="only one Light3D")
        self.do(dict(op="add", id="robot", value=dict(type="Model", asset="hop")), refused="expected model, not sample")

    @patch("arclet_studio.projects.validate")  # asks the installed SDK
    def test_a_3d_scene_needs_an_eye(self, _):
        """The scene can be edited without it, but not built."""
        self.assertEqual(self.rpc["editor.open"]()["problems"], [])
        self.do(dict(op="remove", id="camera_camera3d"))
        found = self.rpc["editor.open"]()["problems"]
        self.assertEqual((found[0]["file"], found[0]["object"]), ("scenes/island.scene.json", "camera"))
        self.rpc["editor.save"]()
        self.rpc["scene.space"]()
        with self.assertRaisesRegex(ValueError, "no Camera3D to see it with"):
            scenes.inspect(self.root)

    @patch("arclet_studio.projects.validate")  # asks the installed SDK
    def test_a_game_without_3d(self, _):
        with self.assertRaisesRegex(ValueError, 'game.json: scenes/island.scene.json has objects in 3D'):
            scenes.inspect(self.root)
        self.assertTrue(self.rpc["scene.space"]()["space"])
        scenes.inspect(self.root)
        meta = json.loads((self.root / "game.json").read_bytes())
        self.assertEqual((meta["display"], meta["requires"]["features"], meta["ram"]), (["color"], ["3d"], 118784))
        kept = (self.root / "game.json").read_bytes()
        self.rpc["scene.space"]()
        self.assertEqual((self.root / "game.json").read_bytes(), kept)

    def test_prefab_keeps_the_place(self):
        self.do(dict(op="prefab", id="crate1", prefab="crate", name="Crate"))
        files = self.rpc["editor.open"]()["files"]
        kinds = [c["type"] for c in files["prefabs/crate.prefab.json"]["objects"][0]["components"]]
        self.assertEqual(kinds, ["Model", "Box3D"])
        self.assertEqual(self.row("crate1")["place"], (40, 8, 20, 0, 0, 0))
        self.assertEqual(self.row("crate1")["models"][0]["asset"], "crate_art")

    def test_values_of_the_running_game(self):
        changes = play.Changes()
        for field, value in (("z", 5), ("yaw", 45)):
            changes.add(dict(scene="island", object="robot", copy=False, field=field, value=value, before=0))
        self.do(*changes.edits(self.rpc["editor.open"]()["files"], None))
        self.assertEqual(self.row("robot")["place"], (0, 0, 5, 45, 0, 0))

    @unittest.skipUnless(os.environ.get("ARCLET_TEST_SDK"), "needs the SDK converters")
    def test_models(self):
        shown = self.rpc["editor.preview"]("crate_art")
        model, texture = shown["model"], shown["textures"]["wood"]
        self.assertEqual((model["points"], model["triangles"], model["low"], model["high"]), (24, 12, [-8] * 3, [8] * 3))
        self.assertEqual(model["materials"], [dict(name="Wood", color=0xffff, shading=1, glow=False, back=False, alpha=255, texture="wood")])
        self.assertEqual(len(base64.b64decode(model["vertices"])), 24 * 16)
        faces = struct.unpack("<48H", base64.b64decode(model["faces"]))
        self.assertLess(max(faces), 24)
        self.assertEqual((texture["width"], texture["hole"], len(base64.b64decode(texture["pixels"]))), (16, None, 512))
        self.assertEqual(len(shown["palette"]), 256)
        row = self.rpc["asset.inspect"]("assets/robot.obj")["assets"][0]["result"]
        self.assertEqual([m["name"] for m in row["model"]["materials"]], ["Suit", "Boots", "Head", "Face"])
        self.assertGreater(row["bytes"], 1000)

    @unittest.skipUnless(os.environ.get("ARCLET_TEST_SDK"), "needs the SDK converters")
    def test_import(self):
        """A model comes with the colours and pictures of its MTL file."""
        out = self.home / "from"
        out.mkdir()
        shutil.copyfile(TEMPLATE / "assets/wood.png", out / "oak.png")
        (out / "table.obj").write_text("mtllib table.mtl\nv 0 0 0\nv 2 0 0\nv 2 1 0\nv 0 1 0\nusemtl Oak\nf 1 2 3 4\nusemtl Red\nf 1 2 3\n")
        (out / "table.mtl").write_text("newmtl Oak\nmap_Kd oak.png\nnewmtl Red\nKd 1 0 0\nnewmtl Unused\nKd 0 0 0\n")
        self.assertEqual(self.rpc["project.add"]("asset", "assets", source=str(out / "table.obj")), dict(path="assets/table.obj"))
        entries = {e["name"]: e for e in json.loads((self.root / "assets.json").read_bytes())}
        self.assertEqual(entries["table"], dict(type="model", file="assets/table.obj", name="table", scale=16,
                                                materials=dict(Oak=dict(texture="oak"), Red=dict(color="#ff0000"))))
        self.assertEqual(entries["oak"]["type"], "texture")
        with self.assertRaisesRegex(ValueError, "used by table"):
            self.rpc["asset.remove"]("oak")
        self.rpc["asset.apply"](dict(entries["oak"], name="planks"), "oak")
        after = {e["name"]: e for e in json.loads((self.root / "assets.json").read_bytes())}
        self.assertEqual(after["table"]["materials"]["Oak"], dict(texture="planks"))
        # The same picture is not taken twice.
        (out / "table.obj").rename(out / "bench.obj")
        self.rpc["asset.apply"](after["planks"], "planks")
        self.rpc["project.add"]("asset", "assets", source=str(out / "bench.obj"))
        names = [e["name"] for e in json.loads((self.root / "assets.json").read_bytes())]
        self.assertIn("bench", names)
        self.assertEqual(len([n for n in names if n.startswith(("oak", "planks"))]), 1)
        with self.assertRaises(ValueError):
            self.rpc["asset.apply"](dict(after["table"], materials=dict(Oak=dict(shading="shiny"))), "table")


if __name__ == "__main__":
    unittest.main()
