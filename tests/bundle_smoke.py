"""One .arcb from Core and CLI, then every target built from that package alone."""
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

from arclet_compat import parse
from arclet_sdk import bundle


def core(project):
    lines = [json.dumps(dict(jsonrpc="2.0", id=i, method=method, params=params)) for i, (method, params) in
             enumerate([("project.open", dict(path=str(project))), ("project.bundle", {})])]
    run = subprocess.run(["arclet-studio", "serve", "--stdio"], input="\n".join(lines) + "\n",
                         stdout=subprocess.PIPE, text=True, encoding="utf-8", timeout=60, check=True)
    replies = {m["id"]: m for m in map(json.loads, run.stdout.splitlines()) if "id" in m}
    return replies[1]["result"]


def main():
    with tempfile.TemporaryDirectory() as folder:
        work = Path(folder).resolve()
        for name in ("a", "b"):
            shutil.copytree(sys.argv[1], work / name / "game")
        (work / "b/game/build").mkdir()
        (work / "b/game/build/local.arc").write_bytes(b"local")
        made = core(work / "a/game")
        blob = Path(made["package"]).read_bytes()
        if shutil.which("arclet"):
            subprocess.run(["arclet", "bundle", work / "b/game", "--out", work / "cli"], check=True, timeout=60)
            assert next((work / "cli").iterdir()).read_bytes() == blob
        assert bundle.export(work / "b/game").blob == blob
        package = bundle.load(blob)
        assert package.digest == made["source_digest"]
        if not os.environ.get("ARCLET_TOOLCHAIN"):
            print("ok bundle, target builds require the Xtensa toolchain")
            return
        for target in ("esp32", "esp32s3"):
            built = [package.build(work / target / str(i), target=target).read_bytes() for i in range(2)]
            assert built[0] == built[1], "target build is not reproducible"
            segments = [s["arch"] for s in parse(built[0], signed=True).info()["segments"]]
            assert segments == [target], segments
            print("ok", target, len(built[0]), "bytes")


if __name__ == "__main__":
    main()
