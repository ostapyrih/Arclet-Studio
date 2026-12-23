"""What a person does every day, through Core with the real compiler and git (PLAN 11.3.10 and 11.3.11).

A run again is quick and never takes an old file. Then a game goes to a server, to a second folder, is changed
in both, is joined and runs."""
import json
import os
from pathlib import Path
import re
import sys
import tempfile
import threading
import time

from arclet_studio import git, projects
from arclet_studio.core import Core
from mcp_smoke import scene_sdk

SECONDS = 1.0 if sys.platform == "linux" else None  # the goal of the plan for a run again
END = "finished", "failed", "stopped"


class Studio:
    def __init__(self, root):
        self.events, self.news = [], threading.Condition()
        self.core = Core(self.heard)
        self.core.open(str(root))
        self.root, self.methods = Path(root), self.core.methods()

    def heard(self, event):
        with self.news:
            self.events.append(event)
            self.news.notify_all()

    def call(self, method, **params):
        return self.methods[method](**params)

    def wait(self, operation, *names, seconds=120):
        with self.news:
            def found():
                return next((e for e in self.events if e.get("operation") == operation and e["event"] in names + END), None)
            assert self.news.wait_for(found, seconds), (names, self.events[-10:])
            return found()

    def work(self, method, **params):
        """A job with its own process, as git and builds are."""
        done = self.wait(self.call(method, **params)["operation"], *END)
        assert done["event"] == "finished", (method, done)
        return done

    def run(self):
        """Seconds until the first picture, and what the game said."""
        start = time.monotonic()
        operation = self.call("session.start", display="color", frames=20)["operation"]
        running = self.wait(operation, "running")
        assert running["event"] == "running", running
        took = time.monotonic() - start
        done = self.wait(operation, *END)
        assert done["event"] == "finished" and not done.get("exitCode"), done
        return took, [e["text"] for e in self.events if e["event"] == "log" and e.get("operation") == operation and e["source"] == "game"]

    def edit(self, name, change):
        path = self.root / name
        path.write_text(change(path.read_text(encoding="utf-8")), encoding="utf-8", newline="\n")


def cache(studio):
    log = "arc::sys().core->log(WORD);"
    studio.edit("scripts/player.cpp", lambda s: s.replace('#include "scene_data.h"', '#include "scene_data.h"\n#include "word.h"')
                .replace("void create(World &w, Actor &a) {", "void create(World &w, Actor &a) {\n  " + log))
    (studio.root / "scripts/word.h").write_text('#define WORD "one"\n')
    studio.edit("studio.json", lambda s: re.sub(r'("start": )"menu"', r'\1"level1"', s))
    times = {}
    times["first"], said = studio.run()
    assert said == ["one"], said
    times["again"], said = studio.run()
    assert said == ["one"], said
    studio.edit("scripts/player.cpp", lambda s: s.replace(log, log + ' arc::sys().core->log("script");'))
    times["script"], said = studio.run()
    assert said == ["one", "script"], said
    (studio.root / "scripts/word.h").write_text('#define WORD "two"\n')
    times["header"], said = studio.run()
    assert said == ["two", "script"], said
    # Another start scene without the hero: nothing of the old tables may stay.
    studio.edit("studio.json", lambda s: re.sub(r'("start": )"level1"', r'\1"menu"', s))
    times["scenes"], said = studio.run()
    assert said == [], said
    # Memory the game asks for is a setting of the compiler, so game.json counts too.
    studio.edit("game.json", lambda s: json.dumps(dict(json.loads(s), ram=1 << 30)))
    operation = studio.call("session.start", display="color", frames=20)["operation"]
    ended = studio.wait(operation, *END)
    assert ended["event"] == "failed" or ended.get("exitCode"), ended
    print("Runs, seconds:", json.dumps({k: round(v, 2) for k, v in times.items()}), flush=True)
    if SECONDS:
        assert times["again"] < SECONDS, times


def history(folder):
    """New project, commit, push, clone, one scene changed from two sides, pull with a merge, and the game runs."""
    pin = scene_sdk()
    server, first, second = folder / "server.git", folder / "island", folder / "copy"
    git.run(folder, "init", "-q", "--bare", "-b", "main", str(server))
    studio = Studio(projects.create(str(first), "Island", pin, "platformer"))
    studio.call("git.init")
    studio.call("git.remote", url=str(server))
    studio.work("git.push")
    studio.work("git.clone", url=str(server), path=str(second))
    other = Studio(second)

    def move(side, name, x):
        """The way a hand moves an object: through the draft, then save."""
        side.call("editor.open")
        level = next(d for f, d in side.call("editor.open")["files"].items() if f.endswith("level1.scene.json"))
        thing = next(o for o in level["objects"] if o["name"] == name)
        place = next(c for c in thing["components"] if c["type"] == "Position2D")
        assert side.call("editor.apply", changes=[dict(op="set", id=place["id"], field="x", value=x)])["applied"]
        assert side.call("editor.save")["saved"]
        side.call("git.commit", message=f"Move {name}", paths=[f["path"] for f in side.call("git.state")["files"]])

    def places(side):
        doc = json.loads((side.root / "scenes/level1.scene.json").read_text(encoding="utf-8"))
        return {o["name"]: c["x"] for o in doc["objects"] for c in o["components"] if c["type"] == "Position2D"}

    one, two = [n for n in places(studio)][:2]
    move(studio, one, 21)
    move(other, two, 43)
    studio.work("git.push")
    assert other.work("git.pull").get("conflicts") == 0
    joined = places(other)
    assert (joined[one], joined[two]) == (21, 43), joined
    other.run()
    other.work("git.push")
    studio.work("git.pull")
    assert places(studio) == joined
    studio.run()
    print("Two sides of one scene joined and running", flush=True)
    for side in (studio, other):
        side.core.close()


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(ignore_cleanup_errors=True) as work:
        work = Path(work).resolve()
        config = work / "config"
        config.write_text("[user]\nname = Smoke\nemail = smoke@example.com\n", encoding="utf-8")
        os.environ.update(GIT_CONFIG_GLOBAL=str(config), GIT_CONFIG_NOSYSTEM="1")
        history(work)
        studio = Studio(projects.create(str(work / "quick"), "Quick", scene_sdk(), "platformer"))
        cache(studio)
        studio.core.close()
