import os
from pathlib import Path
import shutil
import tempfile
import unittest
from unittest.mock import patch

from arclet_studio.core import Core
from arclet_studio.editor import Editor


class EditorTest(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        home = patch.dict(os.environ, ARCLET_HOME=temp.name)
        home.start()
        self.addCleanup(home.stop)
        self.root = shutil.copytree(Path(__file__).resolve().parents[1] / "examples/orbit", Path(temp.name) / "game")
        self.rpc = self.open()
        self.create = dict(op="create", id="extra", name="Extra")
        self.rename = dict(op="set", id="level", field="name", value="Other")

    def open(self):
        core = Core(lambda *args: None)
        self.addCleanup(core.close)
        core.open(self.root)
        return core.methods()

    def test_batch_and_history(self):
        m = self.rpc
        original = m["editor.open"]()["files"]
        applied = m["editor.apply"]([self.create, self.rename, dict(op="copy", id="goal", scene="extra"),
                                     dict(op="duplicate", id="goal")])
        self.assertTrue(applied["applied"])
        files = m["editor.open"]()["files"]
        clone = files["scenes/extra.scene.json"]["objects"][0]
        self.assertNotIn("parent", clone)
        self.assertNotEqual(clone["components"][0]["id"], "spawn")
        self.assertEqual(clone["id"], applied["ids"][2])
        self.assertEqual(m["editor.undo"]()["files"], original)
        self.assertEqual(m["editor.redo"]()["files"], files)
        self.assertTrue(m["editor.save"]()["saved"])
        m["editor.undo"]()
        m["editor.save"]()
        self.assertFalse((self.root / "scenes/extra.scene.json").exists())
        self.assertEqual(self.open()["editor.open"]()["files"], original)
        m["editor.redo"]()
        m["editor.undo"]()
        m["editor.apply"]([self.rename])
        self.assertEqual(m["editor.open"]()["redo"], 0)

    def test_hierarchy(self):
        m = self.rpc
        def spot(id, x=None, **extra):
            place = [dict(id=id + "_p", type="Position2D", x=x, y=0)] if x is not None else []
            return dict(op="add", id="extra", value=dict(id=id, name=id, components=place, **extra))
        self.assertTrue(m["editor.apply"]([self.create, spot("a", 10), spot("b", 5, parent="a"),
                                           spot("c", 1, parent="b"), spot("d", 100), spot("e")])["applied"])
        def rows():
            return [(o["id"], o["depth"], o["x"]) for o in m["scene.layout"]("extra")["objects"]]
        def order(*op):
            self.assertTrue(m["editor.apply"]([dict(op="move", **o) for o in op])["applied"])
            return rows()
        self.assertEqual(rows(), [("a", 0, 10), ("b", 1, 15), ("c", 2, 16), ("d", 0, 100), ("e", 0, 0)])
        # A new parent changes the numbers, not the place on the screen.
        self.assertEqual(order(dict(id="b", parent="d")),
                         [("a", 0, 10), ("d", 0, 100), ("b", 1, 15), ("c", 2, 16), ("e", 0, 0)])
        self.assertEqual(order(dict(id="e", parent="d", before="b"))[2], ("e", 1, 0))
        self.assertEqual([r[0] for r in order(dict(id="a", after="d"))], ["d", "e", "b", "c", "a"])
        self.assertEqual(order(dict(id="b"))[-2:], [("b", 0, 15), ("c", 1, 16)])
        for op in (dict(id="b", parent="c"), dict(id="b", before="b"), dict(id="b", parent="gone")):
            self.assertFalse(m["editor.apply"]([dict(op="move", **op)])["applied"])
        copy = m["editor.apply"]([dict(op="duplicate", id="b")])["ids"][0]
        self.assertEqual([r[1:] for r in rows()[-2:]], [(0, 15), (1, 16)])
        self.assertEqual(rows()[-2][0], copy)
        self.assertTrue(m["editor.apply"]([dict(op="remove", id="b"), dict(op="remove", id="d")])["applied"])
        self.assertEqual([r[0] for r in rows()][:1], ["a"])
        self.assertEqual(len(rows()), 3)

    def test_invalid_group_reports_field(self):
        result = self.rpc["editor.apply"]([self.create, dict(op="set", id="exit", field="target", value="gone")])
        self.assertFalse(result["applied"])
        d = result["diagnostic"]
        self.assertEqual((d["file"], d["scene"], d["object"]), ("scenes/level.scene.json", "level", "world"))
        self.assertTrue(d["field"].endswith("/target"))
        self.assertFalse(self.rpc["editor.open"]()["dirty"])

    def test_recover_and_external_changes(self):
        first = self.rpc
        first["editor.apply"]([self.rename])
        m = self.open()
        self.assertTrue(m["editor.open"]()["recovery"])
        with self.assertRaises(ValueError):
            m["editor.apply"]([self.create])
        recovered = m["editor.recover"]()
        path = "scenes/level.scene.json"
        self.assertEqual(recovered["files"][path]["name"], "Other")
        (self.root / path).write_text((self.root / path).read_text().replace("Orbit", "External"))
        self.assertIn("External", m["editor.compare"]()[path])
        self.assertFalse(m["editor.save"]()["saved"])
        with self.assertRaises(ValueError):
            m["editor.reload"]()
        self.assertEqual(m["editor.reload"](discard=True)["files"][path]["name"], "External")
        with self.assertRaises(ValueError):
            first["editor.save"]()

    def test_partial_save_recovery(self):
        editor = Editor(self.root)
        editor.apply([self.create, self.rename])
        from arclet_studio.editor import atomic
        def interrupted(path, text):
            if path.name == "level.scene.json":
                raise OSError("full disk")
            atomic(path, text)
        with patch("arclet_studio.editor.atomic", interrupted), self.assertRaises(OSError):
            editor.save()
        next_editor = Editor(self.root)
        self.assertFalse(next_editor.recover()["conflicts"])
        self.assertTrue(next_editor.save()["saved"])

    def test_script_link_and_path_escape(self):
        script = self.root / "scripts/control.cpp"
        script.write_text("// author")
        component = dict(type="Script", id="controller", source="scripts/control.cpp")
        m = self.rpc
        self.assertTrue(m["editor.apply"]([dict(op="register", id="Control", source="scripts/control.cpp", fields={}),
                                            dict(op="add", id="goal", value=component)])["applied"])
        result = m["editor.apply"]([dict(op="set", id="controller", field="source", value="scripts/../main.cpp")])
        self.assertFalse(result["applied"])
        m["editor.save"]()
        self.assertEqual(script.read_text(), "// author")

    def test_second_writer_cannot_destroy_autosave(self):
        first = self.rpc
        other = self.open()
        first["editor.open"]()
        other["editor.open"]()
        first["editor.apply"]([self.rename])
        self.assertFalse(other["editor.apply"]([self.create])["applied"])
        with self.assertRaises(ValueError):
            other["editor.reload"](discard=True)
        self.assertTrue(first["editor.save"]()["saved"])
        self.assertEqual(self.open()["editor.open"]()["files"]["scenes/level.scene.json"]["name"], "Other")

    def test_draft_references_and_trace(self):
        m = self.rpc
        self.assertTrue(m["editor.apply"]([self.create, dict(op="set", id="enter",
                                                             field="target", value="extra")])["applied"])
        self.assertEqual(m["editor.trace"](["a"]), ["menu", "extra"])
        self.assertEqual(m["scene.trace"](["a"]), ["menu", "level"])
        self.assertEqual(len(m["editor.references"]("extra")["uses"]), 1)
        self.assertEqual(m["editor.references"]("level")["uses"], [])

    def test_typed_script_registration(self):
        import json
        path = self.root / "studio.json"
        path.write_text(json.dumps(dict(json.loads(path.read_bytes()), runtime={})))
        (self.root / "scripts").mkdir(exist_ok=True)
        (self.root / "scripts/coin.cpp").write_text("// fixture")
        changes = [dict(op="register", id="Coin", source="scripts/coin.cpp",
                        fields=dict(points="int", ready="bool", owner="object")),
                   dict(op="add", id="goal", value=dict(id="reward", type="Script",
                        source="scripts/coin.cpp", values=dict(points=1, ready=True, owner="world")))]
        self.assertTrue(self.rpc["editor.apply"](changes)["applied"])
        self.assertTrue(any(x.endswith("/values/owner") for x in self.rpc["editor.references"]("world")["uses"]))
        for key, value in [("points", True), ("ready", 1), ("owner", "play")]:
            result = self.rpc["editor.apply"]([dict(op="field", id="reward", field=key, value=value)])
            self.assertFalse(result["applied"])
            self.assertEqual(result["diagnostic"]["object"], "goal")
        self.assertTrue(self.rpc["editor.apply"]([dict(op="field", id="reward", field="points", value=5)])["applied"])
        # Other fields: what still fits keeps its value, the rest starts empty.
        self.assertTrue(self.rpc["editor.apply"]([dict(op="fields", id="Coin", source="scripts/coin.cpp", fields=dict(
            points="int", ready="int", target="object"))])["applied"])
        goal = next(o for d in self.rpc["editor.open"]()["files"].values() if "objects" in d
                    for o in d["objects"] if o["id"] == "goal")
        self.assertEqual(next(c for c in goal["components"] if c["id"] == "reward")["values"],
                         dict(points=5, ready=0, target=None))
        for fields in ([], dict(points="float")):
            self.assertFalse(self.rpc["editor.apply"]([dict(op="fields", id="Coin", source="scripts/coin.cpp",
                                                            fields=fields)])["applied"])
