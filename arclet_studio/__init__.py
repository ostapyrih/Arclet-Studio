"""Headless Studio API. No SDK compiler implementation, UI or CLI dependency."""
import argparse
import json
from contextlib import contextmanager
import os
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory

from .platform_io import EXE, add_mac_paths, trust_the_web
from .run import NativeRequest, native_session



def build(directory, **options):
    from arclet_sdk import Project
    return Project.open(directory).build(**options)


def build_info(directory, **options):
    """Build with the pinned SDK and give GUI adapters the artifact-bound report."""
    from arclet_compat import inspect
    package = build(directory, **options)
    return package, inspect(package)


# Match the pinned engine snapshot, independently of the SDK manager version.
ENGINE_ABI = (1, 0)
# Games on older SDKs are moved to this one, never run as they are.
OLDEST_SDK = "0.2.10"


def supported(pin):
    """Whether this Studio works with games of this SDK."""
    import re
    number = lambda text: tuple(int(n) for n in text.split("."))
    return isinstance(pin, str) and bool(re.fullmatch(r"\d+\.\d+\.\d+", pin)) and number(pin) >= number(OLDEST_SDK)


def check_sdk(pin):
    if not supported(pin):
        raise ValueError(f"game.json/sdk: this Studio needs SDK {OLDEST_SDK} or newer; this game has {pin}. "
                         "Switch it in Settings, Game")


def game_abi(sdk):
    """Read the native ABI declared by the selected SDK."""
    import re
    header = Path(sdk) / "engine/include/arclet/abi.h"
    try:
        text = header.read_text(encoding="utf-8")
    except OSError as exc:
        raise ValueError(f"Cannot read {header}. Install the SDK of the game again.") from exc

    def component(part):
        values = re.findall(rf"^[ \t]*#[ \t]*define[ \t]+ARC_ABI_{part}[ \t]+([0-9]+)[ \t]*(?://.*)?$", text, re.M)
        if len(values) != 1:
            raise ValueError(f"Missing or ambiguous ARC_ABI_{part} in {header}")
        return int(values[0])

    return component("MAJOR"), component("MINOR")


def object_cache():
    from arclet_sdk import home
    return home() / "studio/cache/objects"


@contextmanager
def simulation(directory, capture=False):
    """Compile for the host with the project's pinned SDK; keep resources until exit.

    With capture the compiler's messages are kept in CalledProcessError.output."""
    from arclet_sdk import Project, metadata
    project = Project.open(directory)
    check_sdk(metadata(directory).get("sdk"))
    abi = game_abi(project.sdk)
    if abi != ENGINE_ABI:
        raise ValueError(f"This Studio runs games for ABI {ENGINE_ABI[0]}.{ENGINE_ABI[1]}; the game's SDK "
                         f"has ABI {abi[0]}.{abi[1]}")
    with TemporaryDirectory(prefix="arclet-sim-") as tmp:
        output = dict(stdout=subprocess.PIPE, stderr=subprocess.STDOUT, encoding="utf-8",
                      errors="replace") if capture else {}
        subprocess.run([sys.executable, "-X", "utf8", "-IB", Path(__file__).with_name("sim_build.py"),
                        project.sdk, project.path],
                       env=dict(os.environ, ARCLET_BUILD_DIR=tmp, ARCLET_OBJECTS=str(object_cache())), check=True, **output)
        yield Path(tmp) / ("simulator" + EXE)


def command(action, argv):
    if action == "serve":
        from .rpc import serve
        return serve(argv)
    if action == "mcp":
        from .mcp import main as mcp
        return mcp(argv)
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
    parser.add_argument("command", choices=["build", "inspect", "sim", "run", "usb", "online", "serve", "mcp"])
    parser.add_argument("args", nargs=argparse.REMAINDER)
    args = parser.parse_args()
    trust_the_web()
    add_mac_paths()
    try:
        return command(args.command, args.args)
    except KeyboardInterrupt:
        return 130
    except (OSError, ValueError, subprocess.CalledProcessError) as e:
        print(f"arclet-studio: {e}", file=sys.stderr)
        return 1
