"""One disposable process group per operation. Only emit() writes to the parent."""
import inspect
import json
from urllib.error import HTTPError, URLError
from http.client import HTTPException
import os
from pathlib import Path
import re
from .platform_io import pipe_read
from .database_bridge import bridge
from .achievements import bridge as award_bridge
import subprocess
import sys
import time

from . import build_info, native_session, NativeRequest, simulation
from .projects import provider, validate
from .run import DevelopmentError


def host(params, emit):
    media = params["media"]
    with simulation(params["root"]) as binary:
        args = [binary, "--display", params["display"], "--frames", str(params["frames"]),
                "--realtime", "--studio-media", media, "--saves", params["saves"]]
        with bridge(params, args, emit) as cloud, award_bridge(params, args, emit) as awards, subprocess.Popen(
                args, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL) as game:
            def pump():
                if cloud:
                    cloud()
                if awards:
                    awards()

            try:
                with open(media, "rb", buffering=0) as frames:
                    while game.poll() is None:
                        pump()
                        if int.from_bytes(frames.read(4), sys.byteorder):
                            emit("running", media=media)
                            break
                        frames.seek(0)
                        time.sleep(.005)
                # If Core is killed outright its control pipe closes. Never
                # leave a host game running without its owner.
                while game.poll() is None:
                    pump()
                    if pipe_read(sys.stdin, 1, .005 if cloud or awards else .1) == b"":
                        return 1
                return game.returncode
            finally:
                if game.poll() is None:
                    game.kill()


def native(params, emit):
    dev = params.get("development")
    service = params.get("service") or "database"
    limit = (8 << 20) if service == "storage" else 4096
    prefix = "[studio-files] " if service == "storage" else "[studio-db] "
    if dev and params["target"] != "usb":
        raise ValueError("Invalid Development target")
    pending = None
    request = NativeRequest(Path(params["package"]), profile=params.get("profile"),
                            port=params.get("port"), development=(dev, params["version"], service) if dev else None,
                            isolated=params["target"] == "qemu")
    with native_session(request) as game:
        emit("running", compatibility=game.compatibility, **({"player": game.player} if dev else {}))
        while game.exit_code is None:
            key = pipe_read(sys.stdin, 1, 0)
            if key is not None:
                if not key:
                    break
                game.send_input(key)
            line = game.poll()
            if dev and line.startswith(prefix):
                line = line[len(prefix):]
                begin = re.fullmatch(r"begin ([123]) ([0-9]{1,7})", line)
                end = re.fullmatch(r"end (-?[0-9]{1,3}) ([0-9]{1,7})", line)
                if begin and int(begin[2]) <= limit and pending is None:
                    pending = int(begin[2])
                    emit(service + ".begin", action=("get", "put", "delete")[int(begin[1]) - 1])
                elif end and pending is not None and int(end[2]) <= limit:
                    code = int(end[1])
                    if 200 <= code <= 599 or -100 <= code <= -94:
                        emit(service + ".end", code=code, sent=pending, received=int(end[2]))
                        pending = None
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
        sync = provider().load()
        options = dict(prefer=params.get("prefer"), network=params.get("network"),
                       validate=lambda data: validate(root, data))
        sent = received = 0
        status = "success"

        def exchange(upload, download, code):
            nonlocal sent, received, status
            sent += upload
            received = None if download is None or received is None else received + download
            status = code
            emit("transfer", sent=sent, received=received)

        if "on_exchange" in inspect.signature(sync).parameters:
            options["on_exchange"] = exchange
        flags = sync(root, **options)
        return dict(services=flags, outcome=status, **validate(root))
    if params["method"] == "project.build":
        package, info = build_info(root)
        return dict(package=str(package), compatibility=info)
    code = host(params, emit) if params["target"] == "host" else native(params, emit)
    return dict(exitCode=code)


def sync_failure(exc):
    # Never forward exception text, URLs, response bodies or manifest fields.
    if isinstance(exc, HTTPError):
        return exc.code
    if isinstance(exc, TimeoutError) or (isinstance(exc, URLError) and isinstance(exc.reason, TimeoutError)):
        return "timeout"
    if isinstance(exc, (ConnectionError, URLError, HTTPException)):
        return "disconnected"
    if isinstance(exc, ValueError):
        if str(exc).startswith("conflict on "):
            return "conflict"
        if str(exc).startswith("run arclet login"):
            return "authentication"
        return "invalid"
    return "failed"


def main():
    import signal
    signal.signal(signal.SIGINT, signal.default_int_handler)
    output = os.fdopen(os.dup(1), "w", encoding="utf-8")
    os.dup2(2, 1)

    def emit(event, **data):
        print(json.dumps(dict(event=event, **data), default=list), file=output, flush=True)

    params = {}
    try:
        params = json.loads(sys.stdin.buffer.readline())
        if params["method"] == "project.sync":
            try:
                result = perform(params, emit)
            except Exception as exc:
                code = sync_failure(exc)
                emit("failed", reason=f"Project sync failed ({code})", outcome=code)
                return
        else:
            result = perform(params, emit)
        emit("finished", **result)
    except KeyboardInterrupt:
        pass
    except subprocess.CalledProcessError:
        emit("failed", reason="Compilation failed. Check the SDK, toolchain and game sources.")
    except DevelopmentError as exc:
        emit("failed", reason=str(exc))
    except (ValueError, OSError, ImportError) as exc:
        if params.get("development"):
            emit("failed", reason="Development connection or verification failed. Check USB, Wi-Fi and Arclet ID.")
            return
        # Never pass HTTP bodies, arbitrary serial lines or credentials to clients.
        message = str(exc) if isinstance(exc, ValueError) and str(exc).startswith(
            ("conflict on ", "Invalid game.json:", "SDK ", "run arclet login", "This Studio runs")) else type(exc).__name__
        emit("failed", reason=message[:300])


if __name__ == "__main__":
    main()
