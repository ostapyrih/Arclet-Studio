"""Exercise the installed Studio wheel with the source SDK in an isolated home."""
from contextlib import ExitStack
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

from arclet_sdk import install


def main():
    with tempfile.TemporaryDirectory() as work:
        os.environ["ARCLET_HOME"] = work
        source = Path(os.environ["ARCLET_SDK_SOURCE"])
        version = json.loads((source / "sdk.json").read_bytes())["version"]
        sdk = install(version, source=source)
        os.environ["ARCLET_SDK_PIN"] = version
        if os.environ.get("ARCLET_INSPECTOR_SMOKE") == "1":
            subprocess.run([sys.executable, Path(__file__).with_name("scene_game_smoke.py").resolve()],
                           cwd=work, check=True, timeout=300)
            subprocess.run([sys.executable, Path(__file__).with_name("editor_smoke.py").resolve()],
                           cwd=work, check=True, timeout=180)
            subprocess.run([sys.executable, Path(__file__).with_name("scene_smoke.py").resolve()],
                           cwd=work, check=True, timeout=300)
            subprocess.run([sys.executable, Path(__file__).with_name("services.py").resolve(),
                            "--via", "cli", "--service", "database"], cwd=work, check=True, timeout=180)
            subprocess.run([sys.executable, Path(__file__).with_name("inspector_smoke.py").resolve(),
                            sdk / "sdk/examples/beacon-step"], cwd=work, check=True, timeout=60)
        subprocess.run([sys.executable, Path(__file__).with_name("sound_smoke.py").resolve()],
                       cwd=work, check=True, timeout=180)
        subprocess.run([sys.executable, Path(__file__).with_name("bundle_smoke.py").resolve(),
                        sdk / "sdk/examples/beacon-step"], cwd=work, check=True, timeout=180)
        subprocess.run([sys.executable, Path(__file__).with_name("database_smoke.py").resolve(),
                        sdk / "sdk/examples/database-demo"], cwd=work, check=True, timeout=180)
        subprocess.run([sys.executable, Path(__file__).with_name("storage_smoke.py").resolve(),
                        sdk / "sdk/examples/files-demo"], cwd=work, check=True, timeout=180)
        subprocess.run([sys.executable, Path(__file__).with_name("achievements_smoke.py").resolve(),
                        sdk / "sdk/examples/achievements"], cwd=work, check=True, timeout=180)
        subprocess.run([sys.executable, Path(__file__).with_name("matchmaking_smoke.py").resolve()],
                       cwd=work, check=True, timeout=180)
        if all(shutil.which(tool) for tool in ("clang++", "wasm-ld", "node")):
            # Exercise the installed WASM helper directly as worker stderr is private.
            from arclet_studio.wasm import Engine
            with ExitStack() as stack:
                vm = Engine(stack, dict(root=sdk / "sdk/examples/runtime-demo",
                                        media=str(Path(work) / "media")))
                vm.call(1, "start")
                assert vm.call(1, "arc_instance", 1, data=b"a")[0] == 1
                assert vm.call(1, "arc_init", 4)[0] == 1
            subprocess.run([sys.executable, Path(__file__).with_name("server_smoke.py").resolve()],
                           cwd=work, check=True, timeout=60)
            subprocess.run([sys.executable, Path(__file__).with_name("profile_smoke.py").resolve()],
                           cwd=work, check=True, timeout=180)
            subprocess.run([sys.executable, Path(__file__).with_name("runtime_smoke.py").resolve()],
                           cwd=work, check=True, timeout=180)
        else:
            print("Local Runtime demo requires clang++, wasm-ld and node")
        for game, expected in (("beacon-step", "[sim] exit code 0 after 90 frames"),
                               ("online-race", "[sim] exit code 0 after 90 frames"),
                               ("database-demo", "no trusted Database transport"),
                               ("files-demo", "no trusted Files transport")):
            project = Path(work) / game
            shutil.copytree(sdk / "sdk/examples" / game, project)
            if game in ("database-demo", "files-demo"):
                # A local multiplayer transport must not enable Cloud Data.
                manifest = project / "game.json"
                meta = json.loads(manifest.read_text(encoding="utf-8"))
                meta.setdefault("uses", {})["features"] = ["local"]
                manifest.write_text(json.dumps(meta))
            result = subprocess.run(["arclet-studio", "sim", project, "--display", "mono", "--frames", "90"],
                                    cwd=work, stdout=subprocess.PIPE, text=True, timeout=120, check=True)
            if expected not in result.stdout:
                raise RuntimeError(result.stdout)
            print("ok", game)
        subprocess.run([sys.executable, Path(__file__).with_name("rpc_smoke.py").resolve(),
                        sdk / "sdk/examples/beacon-step"], cwd=work, check=True, timeout=420)


if __name__ == "__main__":
    main()
