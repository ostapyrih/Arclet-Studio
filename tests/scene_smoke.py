"""Check the Orbit authoring route through CLI and compare native gameplay frames."""
import json
from pathlib import Path
import shutil
import subprocess
import tempfile


def main():
    with tempfile.TemporaryDirectory() as work:
        root = Path(work)
        game = shutil.copytree(Path(__file__).resolve().parents[1] / "examples/orbit", root / "orbit")
        commands = [("project.open", {"path": str(game)}), ("project.validate", {}),
                    ("scene.trace", {"buttons": ["a", "b"]})]
        requests = "".join(json.dumps(dict(jsonrpc="2.0", id=i, method=method, params=params)) + "\n"
                           for i, (method, params) in enumerate(commands, 1))
        reply = subprocess.run(["arclet", "serve", "--stdio"], cwd=root, input=requests,
                               stdout=subprocess.PIPE, text=True, timeout=30, check=True)
        results = [json.loads(line)["result"] for line in reply.stdout.splitlines()]
        assert results[1]["scenes"]["start"] == "menu"
        assert results[2] == ["menu", "level", "menu"]
        (root / "input.txt").write_text("3 A\n5 -\n10 RIGHT\n102 -\n110 B\n112 -\n")
        for display in ("mono", "color"):
            subprocess.run(["arclet", "sim", game, "--display", display, "--frames", "120",
                            "--input", "input.txt", "--snap", "2,8,105,120", "--out", display],
                           cwd=root, timeout=120, check=True)
            frames = [(root / display / f"frame_{n:05}.png").read_bytes() for n in (2, 8, 105, 120)]
            assert frames[0] == frames[-1] and len(set(frames)) == 3


if __name__ == "__main__":
    main()
