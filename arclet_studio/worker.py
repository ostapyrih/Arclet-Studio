"""One disposable process group per operation. Only emit() writes to the parent."""
import json
import os
from pathlib import Path
import re
import select
import subprocess
import sys
import time

from . import build_info, native_session, NativeRequest, simulation
from .projects import provider, validate


def host(params, emit):
    media = params["media"]
    with simulation(params["root"]) as binary:
        args = [binary, "--display", params["display"], "--frames", str(params["frames"]),
                "--realtime", "--studio-media", media, "--saves", params["saves"]]
        with subprocess.Popen(args, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL) as game:
            try:
                with open(media, "rb", buffering=0) as frames:
                    while game.poll() is None:
                        if int.from_bytes(frames.read(4), sys.byteorder):
                            emit("running", media=media)
                            break
                        frames.seek(0)
                        time.sleep(.005)
                # If Core is killed outright its control pipe closes. Never
                # leave a host game running without its owner.
                while game.poll() is None:
                    if select.select([sys.stdin], [], [], .1)[0] and not os.read(0, 1):
                        return 1
                return game.returncode
            finally:
                if game.poll() is None:
                    game.kill()


def native(params, emit):
    request = NativeRequest(Path(params["package"]), profile=params.get("profile"),
                            port=params.get("port"), isolated=params["target"] == "qemu")
    with native_session(request) as game:
        emit("running", compatibility=game.compatibility)
        while game.exit_code is None:
            if select.select([sys.stdin], [], [], 0)[0]:
                key = os.read(0, 1)
                if not key:
                    break
                game.send_input(key)
            line = game.poll()
            if line.startswith("[profile] "):
                # Only numeric telemetry, never arbitrary game or UART output.
                fields = dict(re.findall(r"\b([a-z_0-9]+)=(-?\d+(?:\.\d+)?)", line[:1024]))
                if fields:
                    emit("profile", metrics=fields)
        return game.exit_code


def perform(params, emit):
    root = Path(params["root"])
    if params["method"] == "project.sync":
        validate(root)
        flags = provider().load()(root, prefer=params.get("prefer"), network=params.get("network"),
                                  validate=lambda data: validate(root, data))
        return dict(services=flags, **validate(root))
    if params["method"] == "project.build":
        package, info = build_info(root)
        return dict(package=str(package), compatibility=info)
    code = host(params, emit) if params["target"] == "host" else native(params, emit)
    return dict(exitCode=code)


def main():
    import signal
    signal.signal(signal.SIGINT, signal.default_int_handler)
    output = os.fdopen(os.dup(1), "w", encoding="utf-8")
    os.dup2(2, 1)

    def emit(event, **data):
        print(json.dumps(dict(event=event, **data), default=list), file=output, flush=True)

    try:
        result = perform(json.loads(sys.stdin.buffer.readline()), emit)
        emit("finished", **result)
    except KeyboardInterrupt:
        pass
    except subprocess.CalledProcessError:
        emit("failed", reason="Compilation failed. Check the SDK, toolchain and game sources.")
    except (ValueError, OSError, ImportError) as exc:
        # Never pass HTTP bodies, arbitrary serial lines or credentials to clients.
        message = str(exc) if isinstance(exc, ValueError) and str(exc).startswith(
            ("conflict on ", "Invalid game.json:", "SDK ", "run arclet login", "This Studio runs")) else type(exc).__name__
        emit("failed", reason=message[:300])


if __name__ == "__main__":
    main()
