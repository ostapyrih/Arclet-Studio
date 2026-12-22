"""Scene Run acceptance with a clean copy of the pinned SDK example."""
import os
import argparse
from pathlib import Path
import re
import shutil
import subprocess
import tempfile
import time

from arclet_sdk import sdk_root
from arclet_studio import NativeRequest, native_session
from editor_smoke import session


STEPS = [(0, "", "MENU score=0"), (5, "A", "LEVEL fresh"), (20, "A", "CONTACT collected"),
         (35, "B", "MENU score=1"), (52, "A", "LEVEL fresh"), (68, "B", "MENU score=0")]


def device(package, profile):
    with native_session(NativeRequest(package, profile=profile, isolated=True)) as game:
        memory = []
        def read():
            line = game.poll()
            if "SCENE " in line:
                print(line, flush=True)
                memory.append(int(re.search(r"used=(\d+)", line)[1]))
            return line
        for _, button, expected in STEPS + [(0, "Q", "[studio] exit 0")]:
            if button:
                until = time.monotonic() + .6
                while time.monotonic() < until:
                    read()
                game.send_input(button.encode())
            until = time.monotonic() + 30
            while time.monotonic() < until:
                line = read()
                if expected in line:
                    print(line, flush=True)
                    break
                assert game.exit_code is None, (game.exit_code, expected)
            else:
                raise TimeoutError(expected)
        assert game.exit_code == 0
        assert len(memory) == 5 and memory[0] == memory[2] == memory[4] < memory[1] == memory[3], memory


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--qemu", metavar="PROFILE")
    args = parser.parse_args()
    with tempfile.TemporaryDirectory() as work:
        root = Path(work)
        game = shutil.copytree(sdk_root(os.environ.get("ARCLET_SDK_PIN", "0.2.7")) / "sdk/examples/scene-run", root / "scene-run")
        subprocess.run(["arclet", "build", game], cwd=root, check=True, timeout=180)
        package = game / "build/scene-run.arc"
        print("Package bytes", package.stat().st_size)
        with session(game) as client:
            call = client.call
            result = call("project.validate")["scenes"]
            assert result["scripts"]["scripts/play.cpp"]["fields"]["target"] == "object"
            assert any(s.endswith("/values/target") for s in call("scene.references", id="goal")["uses"])
            assert call("scene.trace", buttons=["a", "a", "b", "a", "b"]) == ["menu", "level", "level", "menu", "level", "menu"]
            field = dict(op="field", id="control", field="speed", value=True)
            error = call("editor.apply", changes=[field])
            assert not error["applied"] and error["diagnostic"]["field"].endswith("/speed")
            field["value"] = 2
            assert call("editor.apply", changes=[field])["applied"]
            op = call("editor.run", scene="level", frames=20)["operation"]
            client.wait(op, "running")
            assert client.wait(op, "finished")["exitCode"] == 0
            call("editor.reload", discard=True)
        actions = "".join(f"{frame} {key}\n{frame+2} -\n" for frame, key, _ in STEPS if key)
        (root / "input.txt").write_text(actions)
        result = subprocess.run(["arclet", "sim", game, "--display", "mono", "--frames", "90",
                                 "--input", "input.txt", "--snap", "2,12,30,45,60,85", "--out", "frames"],
                                cwd=root, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, timeout=180)
        print(result.stdout)
        result.check_returncode()
        events = re.findall(r"MENU score=\d+|LEVEL fresh|CONTACT collected", result.stdout)
        assert events == [e for _, _, e in STEPS], events
        frames = [(root / "frames" / f"frame_{n:05}.png").read_bytes() for n in (2,12,30,45,60,85)]
        assert frames[0] == frames[5] and frames[1] == frames[4] and len(set(frames)) == 4
        if args.qemu:
            device(package, args.qemu)


if __name__ == "__main__":
    main()
