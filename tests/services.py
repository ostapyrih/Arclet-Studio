"""Run SDK service scenarios from the extracted check archive in a clean directory."""
import os
import argparse
from importlib import import_module
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

from arclet_sdk import sdk_root
from rpc_smoke import Client

PROJECTS = {
    "database": "database-demo",
    "storage": "files-demo",
    "achievements": "achievements",
    "matchmaking": "queue-demo",
    "runtime": "runtime-demo",
    "profile": "profile-demo",
}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--via", choices=("core", "cli"), default="core")
    parser.add_argument("--service", choices=PROJECTS)
    args = parser.parse_args()
    if not __debug__:
        parser.error("Run checks without Python optimization")
    examples = sdk_root(os.environ.get("ARCLET_SDK_PIN", "0.2.4")) / "sdk/examples"
    command = ["arclet"] if args.via == "cli" else [sys.executable, "-IB", "-m", "arclet_studio"]
    for service, name in PROJECTS.items():
        if args.service and args.service != service:
            continue
        if service in ("runtime", "profile"):
            for tool in ("clang++", "wasm-ld", "node"):
                if not shutil.which(tool):
                    parser.error(f"Missing Runtime dependency: {tool}")
        exercise = import_module(service + "_smoke").exercise
        with tempfile.TemporaryDirectory() as work:
            project = shutil.copytree(examples / name, Path(work) / name)
            with subprocess.Popen([*command, "serve", "--stdio"], cwd=work, bufsize=0,
                                  stdin=subprocess.PIPE, stdout=subprocess.PIPE) as process:
                try:
                    client = Client(process)
                    info = client.call("core.info")
                    assert info["protocol"] == "1.0" and info["media"] == "mmap-v1"
                    exercise(client, project)
                    print(f"PASS {service} via {args.via} with Studio Core {info['version']}", flush=True)
                finally:
                    process.stdin.close()
                    try:
                        assert process.wait(timeout=10) == 0
                    except subprocess.TimeoutExpired:
                        process.kill()
                        raise


if __name__ == "__main__":
    main()
