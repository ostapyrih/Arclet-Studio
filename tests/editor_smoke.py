"""Exercise editor commands solely through the installed CLI."""
from contextlib import contextmanager
from pathlib import Path
import shutil
import subprocess
import tempfile
import sys
import time

from rpc_smoke import Client


@contextmanager
def session(game):
    with subprocess.Popen(["arclet", "serve", "--stdio"], cwd=game.parent, bufsize=0,
                          stdin=subprocess.PIPE, stdout=subprocess.PIPE) as process:
        try:
            client = Client(process)
            client.call("project.open", path=str(game))
            yield client
        finally:
            process.stdin.close()
            assert process.wait(timeout=10) == 0


def main():
    with tempfile.TemporaryDirectory() as work:
        game = shutil.copytree(Path(__file__).resolve().parents[1] / "examples/orbit", Path(work) / "orbit")
        (game / "scripts").mkdir(exist_ok=True)
        (game / "scripts/control.cpp").write_text(
            '#include "scene_data.h"\nconst arc::scene::Behaviour game_scripts::Control = {};\n')
        shutil.copy(game / "assets/badge.png", game / "assets/star.png")
        with session(game) as client:
            call = client.call
            assert not call("editor.open")["dirty"]
            first = call("editor.preview", id="prize")
            assert not first["cached"] and first["variants"]["art"]["width"] == 10
            reply = call("editor.apply", changes=[
                dict(op="create", id="bonus", name="Bonus"),
                dict(op="register", id="Control", source="scripts/control.cpp", fields={}),
                dict(op="copy", id="goal", scene="bonus"),
                dict(op="import", id="star", asset=dict(name="star_icon", type="image",
                                                       file="assets/star.png", size=[8, 8])),
                dict(op="add", id="bonus", value=dict(id="player", name="Player", components=[
                    dict(id="picture", type="Sprite", asset="star"),
                    dict(id="control", type="Script", source="scripts/control.cpp"),
                    dict(id="back", type="Transition", button="b", target="menu")])),
                dict(op="set", id="spawn", field="x", value=32)])
            assert reply["applied"], reply
            assert not call("editor.undo")["dirty"]
            assert call("editor.redo")["dirty"]
            assert call("editor.preview", id="prize")["cached"]
            image = call("editor.preview", id="star")
            assert image["cached"] and image["variants"]["art_mono"]["width"] == 8
            # A different valid PNG invalidates only this source, then palette changes affect both.
            shutil.copy(game / "assets/palette.png", game / "assets/star.png")
            assert not call("editor.preview", id="star")["cached"]
            assert call("editor.preview", id="prize")["cached"]
            palette = game / "assets/palette.png"
            palette.write_bytes(palette.read_bytes() + b"\n")
            assert not call("editor.preview", id="star")["cached"]
            assert not call("editor.preview", id="prize")["cached"]
        with session(game) as client:
            call = client.call
            assert call("editor.open")["recovery"]
            assert not call("editor.recover")["conflicts"]
            assert call("editor.trace", buttons=["a"]) == ["menu", "level"]
            op = call("editor.run", scene="bonus", display="mono", frames=90)["operation"]
            info = client.wait(op, "running")
            def frame():
                data = Path(info["media"]).read_bytes()
                slot = int.from_bytes(data[:4], sys.byteorder) & 1
                size = info["width"] * info["height"] * 2
                off = 16 + slot * (8 + size + 16384)
                return data[off:off+size]
            bonus = frame()
            assert any(bonus)
            call("session.input", operation=op, buttons=32)
            until = time.monotonic() + 2
            while frame() == bonus and time.monotonic() < until:
                time.sleep(.025)
            assert frame() != bonus, "B must return from selected bonus scene to menu"
            assert client.wait(op, "finished")["exitCode"] == 0
            assert call("editor.save")["saved"]
            assert "bonus" in call("project.validate")["scenes"]["items"]
            print("Orbit editor OK")


if __name__ == "__main__":
    main()
