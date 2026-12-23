"""An agent makes a small 2D game from an empty project, then plays it to the end on both screens.

A menu, two levels with tiles, an animated hero, coins from a prefab, a counter and doors. On the way an asset
is renamed and the project is reopened. `--build` also builds the .arc with the CLI, `--keep DIR` copies the game.
"""
import argparse
import base64
import json
from pathlib import Path
import shutil
import subprocess
import tempfile
import time

from arclet_studio import projects
from mcp_smoke import Agent, scene_sdk

ART = Path(projects.__file__).with_name("templates") / "platformer"
HERO = """// Runs and jumps; its Body does the rest.
#include "scene_data.h"

namespace {
using namespace arc::scene;

void create(World &w, Actor &a) { w.arrive(a); }

void update(World &w, Actor &a) {
  a.vx = (int(arc::held(ARC_BTN_RIGHT)) - int(arc::held(ARC_BTN_LEFT))) * a.integer("speed");
  if (arc::pressed(ARC_BTN_A) && w.grounded(a)) {
    a.vy = -a.integer("jump");
    play(a.sound("jump_sound"));
  }
}
}  // namespace

const Behaviour game_scripts::Hero = {create, update};
"""


def part(kind, **fields):
    return dict(type=kind, **fields)


def thing(ident, *components, **more):
    return dict(id=ident, name=ident.capitalize(), components=list(components), **more)


def at(x, y):
    return part("Position2D", x=x, y=y)


DOOR = """#include "scene_data.h"
using namespace arc::scene;
static void stay(World &w, Actor &a, Actor &) { if (arc::pressed(ARC_BTN_UP)) w.go(a.spot("to")); }
const Behaviour game_scripts::Door = {nullptr, nullptr, nullptr, stay};
"""


def take(coins):
    return [dict(do="add", value="coins", amount=coins), dict(do="remove")]


class Maker:
    def __init__(self, root):
        self.root, self.agent = root, Agent(root)

    def edit(self, *changes):
        return self.agent.tool("scene_edit", changes=list(changes))

    def add(self, scene, *things):
        self.edit(*(dict(op="add", id=scene, value=t) for t in things))

    def asset(self, file, **settings):
        self.agent.tool("file_write", path="assets/" + file, data=base64.b64encode((ART / "assets" / file).read_bytes()).decode())
        name = Path(file).stem
        kind = dict(png="sprite", wav="sample", song="song", json="strings")[file.split(".")[-1]]
        entry = dict(type=kind, name=name, file="assets/" + file, **settings)
        self.agent.tool("asset_add", path="assets/" + file, entry=entry)
        return next(i for i, n in self.agent.tool("scene_read")["assets"].items() if n == name)

    def level(self, ident):
        """Ground with a gap, a coin before it and a door behind."""
        self.edit(dict(op="create", id=ident, name=ident.capitalize()))
        self.add(ident,
                 thing(ident + "_ground", part("Tiles", id=ident + "_tiles", asset=self.tiles, solid=[0, 1])),
                 thing(ident + "_door", at(150, 40), part("Sprite", asset=self.door), part("Box", width=8, height=16, touches="hero")),
                 thing(ident + "_hero", at(8, 40), part("Animation", clips=[
                     dict(name="still", asset=self.hero, frames=[0], ms=100, loop=True, when="still", next=None, sound=None),
                     dict(name="run", asset=self.hero, frames=[1, 2], ms=100, loop=True, when="moving", next=None, sound=None)]),
                     part("Box", width=10, height=12, tag="hero"), part("Body"),
                     part("Script", source="scripts/hero.cpp", values=dict(speed=60, jump=215, jump_sound=self.jump))),
                 thing(ident + "_start", at(8, 40)),
                 thing(ident + "_camera", part("Camera", object=ident + "_hero")),
                 thing(ident + "_counter", at(2, 2), part("Screen", anchor="top-left"),
                       part("Text", text="{coins}")))
        self.edit(dict(op="paint", id=ident + "_tiles", cells=[
            [x, y, y - 7] for x in range(22) for y in (7, 8) if x not in (9, 10)]))

    def make(self):
        self.hero = self.asset("hero.png", frame=[10, 12], bpp=4)
        self.tiles = self.asset("tiles.png", frame=[8, 8], bpp=4)
        self.coin = self.asset("coin.png", frame=[8, 8], bpp=4)
        self.door = self.asset("door.png", bpp=4)
        self.jump = self.asset("jump.wav")
        self.edit(dict(op="value", id="coins", value=dict(start=0, save=False)))
        self.agent.tool("script_add", name="hero", fields=dict(speed="int", jump="int", jump_sound="sound"), code=HERO)
        self.agent.tool("script_add", name="door", fields=dict(to="spot"), code=DOOR)
        self.level("level1")
        self.level("level2")

        # One coin becomes a prefab; the coin of the second level is worth more.
        self.add("level1", thing("coin1", at(40, 46), part("Animation", clips=[
            dict(name="spin", asset=self.coin, frames=[0, 1, 2, 3], ms=120, loop=True, when=None, next=None, sound=None)]),
            part("Box", width=8, height=8), part("Event", when="touch", tag="hero", do=take(1))))
        self.edit(dict(op="prefab", id="coin1", prefab="coin", name="Coin"))
        self.add("level2", dict(thing("coin2", at(40, 46)), prefab="coin"))
        inside = self.agent.tool("scene_read", id="coin")["objects"][0]["components"]
        taken = next(c["id"] for c in inside if c["type"] == "Event")
        self.edit(dict(op="override", id="coin2", component=taken, field="do", value=take(4)))

        menu = self.agent.tool("scene_read")["start"]
        self.add(menu, thing("screen", part("Screen", anchor="center")),
                 thing("title", at(0, -20), part("Text", text="TWO DOORS", color=10, align="center"), parent="screen"),
                 thing("go", at(-30, 6), part("Box", width=60, height=13), part("Text", text="PLAY", align="center"),
                       part("Button", target="level1", first=True), parent="screen"))
        self.edit(dict(op="add", id="level1_door", value=part("Script", source="scripts/door.cpp", values=dict(to="level2_start"))),
                  dict(op="add", id="level2_door", value=part("Script", source="scripts/door.cpp", values=dict(to="title"))))
        self.menu = menu
        self.agent.tool("scene_save")

        # A new name for the hero's picture: scenes keep their links.
        entry = next(a for a in json.loads((self.root / "assets.json").read_text()) if a["name"] == "hero")
        self.agent.tool("asset_add", path="assets/hero.png", entry=dict(entry, name="runner"))
        assert self.agent.tool("scene_read")["assets"][self.hero] == "runner"
        self.agent.close()
        self.agent = Agent(self.root)
        info = self.agent.tool("scene_read")
        assert not info["unsaved"] and {s["id"] for s in info["scenes"]} == {menu, "level1", "level2"}, info

    def state(self):
        return self.agent.tool("play", action="state")

    def until(self, what, test, seconds=8):
        end = time.monotonic() + seconds
        while time.monotonic() < end:
            state = self.state()
            if test(state):
                return state
            time.sleep(.05)
        raise AssertionError((what, state))

    def player(self, level):
        return next(o for o in self.state()["objects"] if o["id"] == level + "_hero")

    def walk(self, level, coins):
        """To the door with the buttons alone: over the coin, a jump over the gap."""
        press = lambda *steps: self.agent.tool("press", steps=list(steps))
        self.until(level, lambda s: s["scene"] == level)
        first = self.player(level)["x"]
        while (hero := self.player(level))["x"] < 50:
            press(dict(buttons=["RIGHT"], ms=60))
        assert hero["x"] > first and self.state()["numbers"] == dict(coins=coins), (first, hero, self.state())
        for _ in range(60):
            hero = self.player(level)
            if hero["x"] >= 146:
                break
            press(*([dict(buttons=["RIGHT", "A"], ms=500)] if 54 <= hero["x"] < 74 else [dict(buttons=["RIGHT"], ms=50)]))
        assert 140 < hero["x"] < 158, hero
        self.agent.tool("screenshot")
        picture = self.agent.pictures[0]
        press(dict(buttons=["UP"], ms=80))
        return picture

    def play(self, display):
        self.agent.tool("run", display=display)
        pictures = [self.agent.pictures[0]]
        self.until("menu", lambda s: s["scene"] == self.menu)
        self.agent.tool("press", steps=[dict(buttons=["A"], ms=80)])
        pictures.append(self.walk("level1", 1))
        pictures.append(self.walk("level2", 5))
        self.until("the menu again", lambda s: s["scene"] == self.menu)
        self.agent.tool("stop")
        return pictures


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--build", action="store_true")
    parser.add_argument("--keep", type=Path)
    args = parser.parse_args()
    pin = scene_sdk()
    with tempfile.TemporaryDirectory() as work:
        root = projects.create(str(Path(work).resolve() / "two-doors"), "Two doors", pin, "2d")
        maker = Maker(root)
        maker.make()
        for display in "color", "mono":
            for number, picture in enumerate(maker.play(display)):
                if args.keep:
                    args.keep.mkdir(parents=True, exist_ok=True)
                    (args.keep / f"{display}-{number}.png").write_bytes(picture)
            print(display, "played to the end", flush=True)
        maker.agent.close()
        if args.build:
            subprocess.run(["arclet", "build", root], cwd=work, check=True, timeout=300)
            print("package", (root / "build/two-doors.arc").stat().st_size, "bytes")
        if args.keep:
            shutil.copytree(root, args.keep / "two-doors", dirs_exist_ok=True)
    print("level smoke passed")


if __name__ == "__main__":
    main()
