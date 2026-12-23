"""Git in Studio with the real git program: commits, history, and scenes joined by their objects."""
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest
from unittest.mock import patch

from arclet_studio import git


def scene(*objects, **more):
    return dict(schema=1, id="main", name="Main", objects=list(objects), **more)


def thing(ident, x=0, **more):
    return dict(id=ident, name=ident.title(), components=[dict(id=ident + "_p", type="Position2D", x=x, y=0)], **more)


@unittest.skipUnless(shutil.which("git"), "needs git")
class GitTest(unittest.TestCase):
    def setUp(self):
        work = tempfile.TemporaryDirectory(ignore_cleanup_errors=True)
        self.addCleanup(work.cleanup)
        self.work = Path(work.name).resolve()
        config = self.work / "config"
        config.write_text("[user]\nname = Тест\nemail = test@example.com\n[core]\nautocrlf = true\n", encoding="utf-8")
        env = patch.dict(os.environ, GIT_CONFIG_GLOBAL=str(config), GIT_CONFIG_NOSYSTEM="1")
        env.start()
        self.addCleanup(env.stop)
        self.root = self.work / "моя гра"
        self.root.mkdir()
        self.write("game.json", '{"id": "game"}\n')
        self.write("scripts/hero.cpp", "one\ntwo\nthree\nfour\nfive\n")
        self.put(scene(thing("hero"), thing("coin", 5)))

    def write(self, name, text, root=None):
        path = (root or self.root) / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text, encoding="utf-8", newline="\n")

    def put(self, doc, root=None):
        self.write("scenes/main.scene.json", git.encode(doc), root)

    def files(self, root=None):
        return {r["path"]: r["status"] for r in git.state(root or self.root)["files"]}

    def all(self, message, root=None):
        return git.commit(root or self.root, message, list(self.files(root)))

    def test_from_nothing_to_history(self):
        self.assertEqual(git.state(self.root), dict(installed=True, repository=False))
        self.write("build/game.arc", "x")
        state = git.init(self.root)
        self.assertEqual((state["branch"], state["files"], state["commits"], state["upstream"]), ("main", [], True, None))
        self.write("scripts/hero.cpp", "one\nTWO\nthree\nfour\nfive\n")
        self.write("new file.cpp", "x\n")
        (self.root / "game.json").unlink()
        self.assertEqual(self.files(), {"scripts/hero.cpp": "changed", "new file.cpp": "added", "game.json": "deleted"})
        found = git.compare(self.root, "scripts/hero.cpp")
        self.assertEqual([r for r in found["rows"] if r[0] in "+-"], [["-", 2, None, "two"], ["+", None, 2, "TWO"]])
        # Only what is chosen goes into the commit.
        self.assertEqual(set(git.commit(self.root, "Герой", ["scripts/hero.cpp", "new file.cpp"])["files"][0].values()),
                         {"game.json", "deleted"})
        git.discard(self.root, ["game.json"])
        self.assertEqual(self.files(), {})
        history = git.log(self.root)["commits"]
        self.assertEqual([(c["subject"], c["author"]) for c in history], [("Герой", "Тест"), ("First version", "Тест")])
        self.assertEqual([c["subject"] for c in git.log(self.root, "new file.cpp")["commits"]], ["Герой"])
        self.assertEqual({r["path"]: r["status"] for r in git.show(self.root, history[0]["id"])["files"]},
                         {"scripts/hero.cpp": "changed", "new file.cpp": "added"})
        self.assertEqual(len(git.show(self.root, history[1]["id"])["files"]), 5)
        self.assertIn(["+", None, 2, "TWO"], git.compare(self.root, "scripts/hero.cpp", history[0]["id"])["rows"])
        git.restore(self.root, "scripts/hero.cpp", history[1]["id"])
        self.assertIn("two", (self.root / "scripts/hero.cpp").read_text())
        self.write("late.cpp", "x")
        git.discard(self.root, ["late.cpp", "scripts/hero.cpp"])
        self.assertEqual(self.files(), {})
        self.assertFalse((self.root / "late.cpp").exists())

    def test_a_game_inside_a_larger_repository(self):
        subprocess.run(["git", "init", "-q", "-b", "main", self.work], check=True)
        state = git.state(self.root)
        self.assertEqual({r["path"] for r in state["files"]}, {"game.json", "scripts/hero.cpp", "scenes/main.scene.json"})
        self.assertGreater(state["outside"], 0)
        self.all("Game")
        self.assertEqual(self.files(), {})
        self.assertEqual(len(git.log(self.root)["commits"]), 1)
        self.write("game.json", "{}\n")
        self.assertEqual(git.compare(self.root, "game.json")["changes"],
                         [dict(where=["id"], change="removed", before="game", after=None)])

    def test_what_is_refused(self):
        git.init(self.root)
        first = git.log(self.root)["commits"][0]["id"]
        for path in ("../config", "/etc/passwd", ".git/config", "a//b", ""):
            for call in (lambda: git.compare(self.root, path), lambda: git.restore(self.root, path, first)):
                self.assertRaises(ValueError, call)
        self.assertRaises(ValueError, git.discard, self.root, ["game.json"])
        for name in ("--orphan", "a b", "nothing"):
            self.assertRaises(ValueError, git.switch, self.root, name)
        for url in ("--upload-pack=x", "ext::sh -c x", "https://me:secret@example.com/a.git"):
            self.assertRaises(ValueError, git.remote, self.root, url)
            self.assertRaises(ValueError, git.clone, url, str(self.work / "copy"))
        self.assertNotIn("token", git.clean("fatal: https://token@example.com/a"))
        self.write("other.cpp", "x")
        (self.work / "config").write_text("")
        with self.assertRaises(git.GitError) as raised:
            self.all("No author")
        self.assertEqual(raised.exception.code, "identity")
        git.identity(self.root, "Me", "me@example.com")
        self.all("Author")

    def two(self):
        """Two folders with one server."""
        git.init(self.root)
        subprocess.run(["git", "init", "-q", "--bare", "-b", "main", self.work / "server"], check=True)
        git.remote(self.root, str(self.work / "server"))
        git.push(self.root)
        other = self.work / "other"
        self.assertEqual(git.clone(str(self.work / "server"), str(other)), dict(path=str(other), game=True))
        return other

    def test_the_author_is_asked_once(self):
        (self.work / "config").write_text("")
        for name in ("one", "two"):
            (self.work / name).mkdir()
            git.init(self.work / name)
        self.assertIsNone(git.identity(self.work / "one"))
        git.identity(self.work / "one", "Ada", "ada@example.com")
        self.assertEqual(git.identity(self.work / "two"), dict(name="Ada", email="ada@example.com"))
        self.assertNotIn("Ada", (self.work / "one/.git/config").read_text())

    def test_one_scene_from_two_sides(self):
        other = self.two()
        self.assertNotIn(b"\r", (other / "scenes/main.scene.json").read_bytes())
        self.put(scene(thing("hero", 7), thing("coin", 5), thing("door")))
        self.all("Mine")
        self.put(scene(thing("star"), thing("coin", 9), thing("hero")), other)
        self.all("Theirs", other)
        git.push(other)
        with self.assertRaises(git.GitError) as raised:
            git.push(self.root)
        self.assertEqual(raised.exception.code, "behind")
        self.assertEqual(git.pull(self.root), dict(conflicts=0))
        joined = json.loads((self.root / "scenes/main.scene.json").read_text(encoding="utf-8"))
        self.assertEqual([(o["id"], o["components"][0]["x"]) for o in joined["objects"]],
                         [("star", 0), ("coin", 9), ("door", 0), ("hero", 7)])
        self.assertIsNone(git.state(self.root)["busy"])
        self.assertTrue(git.log(self.root)["commits"][0]["merge"])
        git.push(self.root)
        self.assertEqual(git.pull(other), dict(conflicts=0))
        self.assertEqual(git.state(other)["behind"], 0)

    def test_conflicts_wait_for_a_person(self):
        other = self.two()
        self.put(scene(thing("hero", 7), thing("coin", 5)))
        self.write("scripts/hero.cpp", "one\nMINE\nthree\nfour\nfive\n")
        self.write("game.json", '{"id": "game", "a": 1}\n')
        self.all("Mine")
        self.put(scene(thing("hero", 8), thing("coin", 6)), other)
        self.write("scripts/hero.cpp", "one\nTHEIRS\nthree\nfour\nFIVE\n", other)
        (other / "game.json").unlink()
        self.all("Theirs", other)
        git.push(other)
        self.assertEqual(git.pull(self.root), dict(conflicts=3))
        with self.assertRaises(git.GitError):
            git.commit(self.root, "Too early")
        self.assertEqual(git.conflict(self.root, "scenes/main.scene.json")["parts"],
                         [dict(where=["Hero", "Position2D", "x"], mine="7", theirs="8", both=False)])
        self.assertRaises(ValueError, git.resolve, self.root, "scenes/main.scene.json", ["both"])
        git.resolve(self.root, "scenes/main.scene.json", ["theirs"])
        self.assertEqual(json.loads((self.root / "scenes/main.scene.json").read_text(encoding="utf-8")),
                         scene(thing("hero", 8), thing("coin", 6)))
        part, = git.conflict(self.root, "scripts/hero.cpp")["parts"]
        self.assertEqual((part["where"], part["mine"], part["theirs"], part["both"]), (["2"], "MINE\n", "THEIRS\n", True))
        git.resolve(self.root, "scripts/hero.cpp", ["both"])
        self.assertEqual((self.root / "scripts/hero.cpp").read_text(), "one\nMINE\nTHEIRS\nthree\nfour\nFIVE\n")
        self.assertIsNone(git.conflict(self.root, "game.json")["parts"][0]["theirs"])
        git.resolve(self.root, "game.json", ["theirs"])
        self.assertFalse((self.root / "game.json").exists())
        state = git.commit(self.root, "Joined")
        self.assertEqual((state["busy"], state["files"], state["behind"]), (None, [], 0))

    def test_through_core(self):
        """The window's way: the server in the background, files read again, unsaved scenes refused."""
        import queue
        from arclet_studio.core import Core
        events = queue.Queue()
        core = Core(events.put)
        self.addCleanup(core.close)
        methods = core.methods()

        def job(name, **params):
            number = methods["git." + name](**params)["operation"]
            while True:
                event = events.get(timeout=60)
                if event.get("operation") == number and event["event"] in ("finished", "failed", "cancelled"):
                    core.idle()
                    return event

        other = self.two()
        copy = self.work / "copy"
        self.assertEqual(job("clone", url=str(self.work / "server"), path=str(copy))["event"], "finished")
        self.assertEqual(self.files(copy), {})
        core.root = copy
        self.write("scripts/hero.cpp", "mine\n", copy)
        methods["git.commit"]("Mine", ["scripts/hero.cpp"])
        self.write("game.json", '{"id": "game", "b": 2}\n', other)
        self.all("Theirs", other)
        git.push(other)
        failed = job("push")
        self.assertEqual((failed["event"], failed.get("code")), ("failed", "behind"))
        self.assertEqual(job("pull")["event"], "finished")
        self.assertEqual(job("push")["event"], "finished")
        self.assertIn('"b"', (copy / "game.json").read_text())
        self.assertEqual(methods["git.state"]()["ahead"], 0)

    def test_a_level_painted_by_two(self):
        level = lambda *rows: scene(dict(id="map", name="Map", components=[dict(id="t", type="Tiles", asset="a", rows=list(rows))]))
        self.put(level("1,1,1", "2,2,2"))
        git.init(self.root)
        git.switch(self.root, "level", create=True)
        self.put(level("1,1,9", "2,2,2", "3"))
        self.all("Theirs")
        git.switch(self.root, "main")
        self.put(level("8,1,1", "2,2,2"))
        self.all("Mine")
        self.assertEqual(git.merge(self.root, "level"), dict(conflicts=0))
        rows = json.loads((self.root / "scenes/main.scene.json").read_text(encoding="utf-8"))["objects"][0]["components"][0]["rows"]
        self.assertEqual(rows, ["8,1,9", "2,2,2", "3,-1,-1"])

    def test_a_merge_can_be_given_up(self):
        git.init(self.root)
        git.switch(self.root, "side", create=True)
        self.write("scripts/hero.cpp", "side\n")
        self.all("Side")
        git.switch(self.root, "main")
        self.write("scripts/hero.cpp", "main\n")
        self.all("Main")
        self.assertEqual(git.merge(self.root, "side"), dict(conflicts=1))
        self.assertRaises(ValueError, git.switch, self.root, "side")
        self.assertIsNone(git.abort(self.root)["busy"])
        self.assertEqual((self.root / "scripts/hero.cpp").read_text(), "main\n")
        self.assertEqual(git.branches(self.root), dict(local=["main", "side"], remote=[]))


if __name__ == "__main__":
    unittest.main()
