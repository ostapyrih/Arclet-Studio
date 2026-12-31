"""One disposable process group per operation. Only emit() writes to the parent."""
from contextlib import ExitStack
from .matchmaking import Queue
from .runtime import Runtime
import inspect
import json
from urllib.error import HTTPError, URLError
from http.client import HTTPException
import os
from pathlib import Path
import queue
import re
from .platform_io import pipe_read, trust_the_web
from .database_bridge import bridge
from .achievements import bridge as award_bridge
from . import driver
from .console import session as console_session
import subprocess
import sys
import tempfile
import threading
import time

from . import build_info, git, github, native_session, NativeRequest, object_cache, objects, scenes, simulation, tools
from .projects import provider, validate
from .play import Live
from .devconsole import BoardError
from .link import Local
from .run import DevelopmentError, NoReply, UsbRunError


def _host_status(games, drain_runtime):
    # A Runtime peer may still be waiting for the last RPC or instance tick.
    # Keep pumping while it finishes, without waiting forever on an open game.
    deadline = None
    while True:
        codes = [game.poll() for game in games]
        failure = next((code for code in codes if code), None)
        if failure is not None:
            yield failure
            return
        if 0 in codes:
            if not drain_runtime or None not in codes:
                yield 0
                return
            if deadline is None:
                deadline = time.monotonic() + 2
            if time.monotonic() >= deadline:
                yield 0
                return
        yield None


def host(params, emit):
    with simulation(params["root"], capture=True) as binary, ExitStack() as stack:
        paired = "clients" in params
        queue = Queue(stack, emit) if paired and "runtime" not in params else None
        transport = Runtime(stack, emit, params) if "runtime" in params else queue
        games, screens, pumps, meters = [], [], [], []
        for client in params.get("clients", [{}]):
            opts = {**params, **client}
            media = opts["media"]
            args = [binary, "--display", params["display"], "--frames", str(params["frames"]),
                    *(["--studio-touch", opts["touch"]] if "touch" in opts else []),
                    "--lang", opts.get("language", "en"), "--realtime", "--studio-media", media, "--studio-play", opts["play"], "--saves", opts["saves"]]
            notify = emit
            launch = {}
            if transport:
                child, launch = transport.attach(stack, opts["player"])
            if paired:
                def notify(event, player=client["player"], **data):
                    emit(event, player=player, **data)
            if isinstance(transport, Runtime):
                def notify(event, send=notify, player=opts["player"], **data):
                    if event in ("database.end", "storage.end"):
                        transport.service_used(player)
                    send(event, **data)
            for service in (bridge, award_bridge):
                pump = stack.enter_context(service(opts, args, notify))
                if pump:
                    pumps.append((opts.get("player"), pump))
            game = stack.enter_context(subprocess.Popen(
                args, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, **launch))
            reader = threading.Thread(target=console, args=(game.stdout, emit, opts.get("player") if paired else None))
            reader.start()
            stack.callback(reader.join)
            stack.callback(game.kill)
            if transport:
                child.close()
            games.append(game)
            screens.append(stack.enter_context(open(media, "rb", buffering=0)))
            meters.append([Live(Path(opts["play"])), 0, dict(player=client["player"]) if paired else {}])
        if transport:
            pumps.append((None, transport.pump))
        ready = False
        for status in _host_status(games, paired and "runtime" in params):
            if status is not None:
                return status
            if paired:
                for game, client in zip(games, params["clients"]):
                    if game.returncode is not None:
                        transport.links.pop(client["player"], None)
            for meter in meters:
                sample = meter[0].performance(meter[1])
                if sample:
                    meter[1] = sample[0]
                    emit("profile", metrics=sample[1], **meter[2])
            for player, pump in pumps:
                if not paired or player is None or player in transport.links:
                    pump()
            if not ready:
                for screen in screens:
                    screen.seek(0)
                if all(int.from_bytes(s.read(4), sys.byteorder) for s in screens):
                    ready = True
                    if paired:
                        emit("running", clients=[dict(player=c["player"], media=c["media"]) for c in params["clients"]])
                    else:
                        emit("running", media=media)
            if pipe_read(sys.stdin, 1, .005 if pumps or not ready else .1) == b"":
                return 1


PROBLEM = re.compile(r"(.+?):(\d+):(?:(\d+):)? (?:fatal )?(error|warning): (.*)")


def problems(root, output):
    """Compiler messages by file and line, files of the game relative to it."""
    rows = []
    root = Path(root).resolve()
    for line in (output or "").splitlines():
        match = PROBLEM.fullmatch(line.strip())
        if not match:
            continue
        name, row, column, severity, message = match.groups()
        path = Path(os.path.normpath(root / name))
        found = dict(file=path.relative_to(root).as_posix() if path.is_relative_to(root) else path.name,
                     project=path.is_relative_to(root), line=int(row), column=int(column or 0),
                     severity=severity, message=message[:400])
        if found not in rows:
            rows.append(found)
    return sorted(rows, key=lambda r: r["severity"] != "error")[:50]


def console(stream, emit, player=None):
    """What the game writes with arc::log and what stopped it. A flood is cut, not the game."""
    tags = {} if player is None else dict(player=player)
    second, count = 0, 0
    for raw in stream:
        now = int(time.monotonic())
        if now != second:
            if count > 100:
                emit("log", source="studio", text=f"{count - 100} more lines", **tags)
            second, count = now, 0
        count += 1
        if count > 100:
            continue
        text = raw.decode("utf-8", "replace").rstrip()[:400]
        game = text.startswith("[game] ")
        if text:
            emit("log", source="game" if game else "studio", text=text[7:] if game else text, **tags)


def compiler_errors(output):
    """The first error with what follows it, short enough for a console."""
    lines = (output or "").splitlines()
    first = next((i for i, line in enumerate(lines) if re.search(r"error|Error|cannot|undefined", line)), 0)
    return [line[:400] for line in lines[max(0, first - 2):first + 30]]


def consoles(params, emit, services=None):
    """Two consoles with one game, virtual or on USB. The first to leave the game ends both."""
    ready, ended = threading.Barrier(len(params["clients"])), threading.Event()
    results = []
    fields = "player", "device", "port", "media", "width", "height"
    keys = {client["player"]: queue.SimpleQueue() for client in params["clients"]}

    def one(client):
        def notify(event, **data):
            if event == "running":
                ready.wait()
                if client is not params["clients"][0]:
                    return
                data = dict(device=client.get("device"), clients=[{k: c[k] for k in fields if c.get(k)}
                                                                  for c in params["clients"]])
                emit(event, **data)
            else:
                emit(event, **dict(data, player=client["player"]))
        try:
            results.append(native({**params, **client}, notify, ended, keys[client["player"]], services))
        except threading.BrokenBarrierError:
            pass  # the other console did not start and says why
        except BaseException as exc:
            results.append(exc)
        finally:
            ended.set()
            ready.abort()
    threads = [threading.Thread(target=one, args=(client,)) for client in params["clients"]]
    for thread in threads:
        thread.start()
    try:
        while any(thread.is_alive() for thread in threads):
            key = pipe_read(sys.stdin, 1, .1)
            if key == b"":
                ended.set()
            elif key:  # HOME: the game ends on both
                for waiting in keys.values():
                    waiting.put(key)
    finally:
        ended.set()
    if isinstance(results[0], BaseException):
        raise results[0]
    return results[0]


def native(params, emit, ended=None, keys=None, services=None):
    dev = params.get("development")
    service = params.get("service")
    limit = (8 << 20) if service == "storage" else 4096
    prefix = "[studio-files] " if service == "storage" else "[studio-db] "
    pending = None
    virtual = params["target"] == "qemu"
    if virtual:
        launch = console_session(params, emit)
    else:
        launch = native_session(NativeRequest(
            Path(params["package"]), port=params["port"], local=bool(services),
            development=(dev, params["version"], service) if service else None))
    with launch as game:
        emit("running", compatibility=game.compatibility, **({"player": game.player} if service else {"player": params["player"]} if services else {}),
             **({"media": params["media"], "device": params["device"]} if virtual else {}))
        game.on_log = lambda text: emit("log", source="console", text=text[:400])
        own = {}
        link = services.attach(params["player"], game.conn.write, game.prefix) if services else None
        while game.exit_code is None:
            if services:
                services.check()
            if ended and ended.is_set():
                break
            if keys is None:
                key = pipe_read(sys.stdin, 1, 0)
            else:
                key = None if keys.empty() else keys.get()
            if key is not None:
                if not key:
                    break
                game.send_input(key)
            line = game.poll()
            if virtual and game.panel.failure:
                raise ValueError("The emulator stopped showing its screen: " + game.panel.failure)
            if link and line.startswith("[link] "):
                link(line)
            elif line.startswith("[game] "):
                emit("log", source="game", text=line[7:407])
            elif virtual and line and not line.startswith("[profile] "):
                emit("log", source="console", text=line[:400])
            if service and line.startswith(prefix):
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
                # Only telemetry of Arclet OS, never arbitrary game or UART output.
                fields = {k: float(v) if "." in v else int(v)
                          for k, v in re.findall(r"\b([a-z_0-9]+)=(-?\d+(?:\.\d+)?)", line[:1024])}
                task = re.match(r"\[profile\] task=([\w .-]{1,16}) id=", line)
                if task:
                    fields["task"] = task[1]  # named by Arclet OS
                # What the game itself uses comes just before the frames of the same second.
                if line.startswith("[profile] game "):
                    own = fields
                elif fields:
                    if "frames" in fields:
                        fields.update(own)
                        own = {}
                    emit("profile", metrics=fields)
        if not virtual and game.exit_code == -1 and driver.needed(game.compatibility):
            emit("log", source="studio", text="A game in 3D needs the 3D driver on the console: Store > Drivers")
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
    if params["method"] == "tools.install":
        tools.install(params["name"], lambda done, total: emit("progress", done=done, total=total))
        return dict(tool=params["name"])
    if params["method"] == "git.publish":
        return github.publish(root, params["name"], params["owner"], params["private"], params["description"])
    if params["method"] == "git.link":
        return github.link(root, params["url"], params["join"])
    if params["method"].startswith("git."):
        action = params["method"][4:]
        return git.clone(params["url"], params["path"]) if action == "clone" else getattr(git, action)(root)
    if params["method"].startswith("console."):
        from . import board
        with board.connect(params["port"]) as console:
            if params["method"] == "console.install":
                console.install(Path(params["package"]).read_bytes(), lambda done, total: emit("progress", done=done, total=total))
            elif params["method"] == "console.remove":
                console.remove(params["id"])
            return dict(console=dict(port=params["port"], board=console.name, games=console.games()))
    if params["method"] == "sdk.install":
        import arclet_sdk
        arclet_sdk.install_published(params["pin"])
        return dict(sdk=params["pin"])
    if params["method"] == "project.build":
        import arclet_sdk
        scenes.inspect(root)
        with tempfile.TemporaryFile() as log:
            # The SDK's compiler driver writes to this process's own output.
            for stream in (1, 2):
                os.dup2(log.fileno(), stream)
            if arclet_sdk.metadata(root).get("server"):
                # The SDK builds server code itself, with the same tools as a Local run.
                if not tools.ready("server"):
                    raise ValueError("Server code needs its build tools: install them in Studio on the SDK page")
            # The SDK puts this in front of its compiler; servers and releases build without it.
            os.environ["ARCLET_COMPILER_LAUNCHER"] = json.dumps([sys.executable, "-X", "utf8", "-IB", objects.__file__])
            os.environ["ARCLET_OBJECTS"] = str(object_cache())
            try:
                package, info = build_info(root)
            except subprocess.CalledProcessError as exc:
                log.seek(0)
                exc.output = log.read().decode("utf-8", "replace")
                raise
            objects.trim(object_cache())
        return dict(package=str(package), compatibility=info)
    if params["target"] == "host":
        scenes.inspect(root)
    if params["target"] == "host":
        return dict(exitCode=host(params, emit))
    run = consoles if "clients" in params else native
    if not params.get("local"):
        return dict(exitCode=run(params, emit))
    with Local(params, emit) as services:
        return dict(exitCode=run(params, emit, services=services))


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

    lock = threading.Lock()

    def emit(event, **data):
        with lock:
            print(json.dumps(dict(event=event, **data), default=list), file=output, flush=True)

    params = {}
    try:
        trust_the_web()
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
    except subprocess.CalledProcessError as exc:
        emit("failed", reason="Compilation failed. Check the SDK, toolchain and game sources.",
             output=compiler_errors(exc.output), problems=problems(params["root"], exc.output))
    except (BoardError, git.GitError) as exc:
        emit("failed", reason=str(exc), code=exc.code)
    except (DevelopmentError, UsbRunError) as exc:
        emit("failed", reason=str(exc))
    except (ValueError, OSError, ImportError) as exc:
        virtual = params.get("target") == "qemu"
        if params.get("development") and not (virtual and isinstance(exc, ValueError)):
            emit("failed", reason="Development connection or verification failed. Check USB, Wi-Fi and Arclet ID.")
            return
        if params.get("target") == "usb" and params.get("method") == "session.start":
            if isinstance(exc, NoReply):
                reason = "The console did not answer the USB handshake. Check Developer mode and the selected port."
            elif isinstance(exc, OSError):
                reason = "USB run failed during file or port access. Check the package, cable and selected port."
            else:
                reason = "USB run failed. Check the game package and whether the console restarted."
            emit("failed", reason=reason)
            return
        # Never pass HTTP bodies, arbitrary serial lines or credentials to clients.
        if isinstance(exc, FileNotFoundError) and params.get("target") == "host":
            emit("failed", reason="C++ compiler not found. Install one with zlib and add it to PATH.")
            return
        # What a tool or a virtual console says about itself has nothing private in it.
        local = params.get("method") == "tools.install" or virtual
        message = str(exc) if isinstance(exc, ValueError) and (local or str(exc).startswith(
            ("conflict on ", "Invalid game.json:", "SDK ", "Server code ", *scenes.FILES, "run arclet login", "This Studio runs"))) else type(exc).__name__
        emit("failed", reason=message[:300])


if __name__ == "__main__":
    main()
