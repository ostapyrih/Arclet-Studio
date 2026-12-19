"""Headless Studio API. No SDK compiler implementation, UI or CLI dependency."""
import argparse
import json
from contextlib import contextmanager
import os
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory

from .run import NativeRequest, native_session



def build(directory, **options):
    from arclet_sdk import Project
    return Project.open(directory).build(**options)


def build_info(directory, **options):
    """Build with the pinned SDK and give GUI adapters the artifact-bound report."""
    from arclet_compat import inspect
    package = build(directory, **options)
    return package, inspect(package)


# The game ABI of the host engine in arclet_studio/engine. Until 1.0 each ABI
# minor changes the SystemApi table, so only games built for it can run.
ENGINE_ABI = (0, 3)


def game_abi(sdk):
    """The ABI of an installed SDK, read from its system_api.h."""
    import re
    text = (Path(sdk) / "engine/include/arclet/system_api.h").read_text(encoding="utf-8")
    return tuple(int(re.search(rf"#define ARCLET_ABI_{part} (\d+)", text)[1]) for part in ("MAJOR", "MINOR"))


@contextmanager
def simulation(directory):
    """Compile for the host with the project's pinned SDK; keep resources until exit."""
    from arclet_sdk import Project
    project = Project.open(directory)
    abi = game_abi(project.sdk)
    if abi != ENGINE_ABI:
        raise ValueError(f"This Studio runs games for ABI {ENGINE_ABI[0]}.{ENGINE_ABI[1]}; the game's SDK "
                         f"has ABI {abi[0]}.{abi[1]}. Pin SDK 0.1.11 or newer in game.json and rebuild.")
    with TemporaryDirectory(prefix="arclet-sim-") as tmp:
        subprocess.run([sys.executable, "-IB", Path(__file__).with_name("sim_build.py"),
                        project.sdk, project.path],
                       env=dict(os.environ, ARCLET_BUILD_DIR=tmp), check=True)
        yield Path(tmp) / "simulator"


def command(action, argv):
    if action == "run":
        from .run import main as run
        return run(argv)
    if action == "sim":
        parser = argparse.ArgumentParser(prog="arclet sim")
        parser.add_argument("project", type=Path)
        parser.add_argument("args", nargs=argparse.REMAINDER)
        opts = parser.parse_args(argv)
        with simulation(opts.project) as binary:
            return subprocess.call([binary, *opts.args])
    if action == "build":
        parser = argparse.ArgumentParser(prog="arclet-studio build")
        parser.add_argument("project", type=Path)
        opts = parser.parse_args(argv)
        from arclet_compat import summary
        package, info = build_info(opts.project, report=True)
        print(summary(info))
        print(package)
        return 0
    if action == "inspect":
        from arclet_compat import inspect, summary
        parser = argparse.ArgumentParser(prog="arclet-studio inspect")
        parser.add_argument("package", type=Path)
        parser.add_argument("--json", action="store_true")
        opts = parser.parse_args(argv)
        info = inspect(opts.package)
        print(json.dumps(info, ensure_ascii=False, indent=2) if opts.json else summary(info))
        return 0
    module = {"usb": "devconsole", "online": "match"}[action]
    return subprocess.call([sys.executable, "-m", "arclet_studio." + module, *argv])


def main():
    parser = argparse.ArgumentParser(prog="arclet-studio", description=__doc__)
    parser.add_argument("command", choices=["build", "inspect", "sim", "run", "usb", "online"])
    parser.add_argument("args", nargs=argparse.REMAINDER)
    args = parser.parse_args()
    try:
        return command(args.command, args.args)
    except KeyboardInterrupt:
        return 130
    except (OSError, ValueError, subprocess.CalledProcessError) as e:
        print(f"arclet-studio: {e}", file=sys.stderr)
        return 1
