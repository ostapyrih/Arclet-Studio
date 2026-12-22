"""Isolated Local WASM host. One engine process per Studio operation."""
import json
import os
from pathlib import Path
from queue import Queue, Empty
import subprocess
import sys
from threading import Thread

import arclet_sdk as sdk

from . import object_cache, objects, tools


class Trap(ValueError):
    pass


class Engine:
    def __init__(self, stack, params):
        root = Path(params["root"])
        source = (root / sdk.metadata(root)["server"]).resolve()
        if not source.is_relative_to(root / "server") or source.suffix != ".cpp":
            raise ValueError("Invalid game.json: expected a C++ source in server/")
        if not tools.ready("server"):
            raise ValueError("Server code needs its build tools: install them in Studio on the SDK page, "
                             "or put clang++, wasm-ld and Node.js on PATH")
        zig, node = os.environ.get("ARCLET_ZIG"), os.environ.get("ARCLET_NODE", "node")
        # Use the same freestanding ABI and memory ceiling as SDK build_game.py.
        wasm = Path(params.get("clients", [params])[0]["media"]).with_name("server.wasm")
        made, target = wasm.with_suffix(".o"), "wasm32-freestanding" if zig else "wasm32"
        env = dict(os.environ, ZIG_GLOBAL_CACHE_DIR=str(wasm.parent), ZIG_LOCAL_CACHE_DIR=str(wasm.parent))
        code, output = objects.Cache(object_cache(), wasm.parent).compile(
            [*([zig, "c++"] if zig else ["clang++"]), "--target=" + target, "-std=c++20", "-ffreestanding", "-mbulk-memory", "-Oz",
             "-fno-exceptions", "-fno-rtti", "-I" + str(sdk.Project.open(root).sdk / "sdk/include"), "-c", str(source), "-o", str(made)], env)
        if output:
            print(output, end="", file=sys.stderr, flush=True)
        if code:
            raise subprocess.CalledProcessError(code, "server code")
        subprocess.run([*([zig, "wasm-ld"] if zig else ["wasm-ld"]), "--no-entry", "--strip-all", "--max-memory=1048576",
                        "--export-if-defined=arc_instance", "--export-if-defined=arc_transfer", made, "-o", wasm],
                       check=True, stdout=subprocess.DEVNULL, env=env)
        made.unlink()
        if wasm.stat().st_size > 1 << 20:
            raise ValueError("SDK WASM exceeds 1 MiB")
        self.profile = params.get("profileRuntime", False)
        self.metrics = None
        self.proc = stack.enter_context(subprocess.Popen(
            [node, Path(__file__).with_name("runtime.cjs"), wasm],
            stdin=subprocess.PIPE, stdout=subprocess.PIPE))
        self.answers = Queue()

        def read():
            for line in self.proc.stdout:
                self.answers.put(line)
            self.answers.put(b"null")

        reader = Thread(target=read, daemon=True)
        reader.start()
        stack.callback(reader.join, 1)
        stack.callback(self.proc.kill)
        try:
            # Windows checks a program it has not run before, which takes a while.
            state, exports = json.loads(self.answers.get(timeout=30)) or (None, [])
        except Empty as exc:
            raise Trap("SDK Node.js startup timed out") from exc
        if state != "ready" or not {"arc_event", "arc_buffer", "memory"}.issubset(exports):
            raise Trap("SDK WASM host failed to initialize. Check Node.js and the server exports.")

    def call(self, ident, name, *args, data=b""):
        self.metrics = None
        request = dict(profile=self.profile, id=ident, name=name, args=args, data=data.hex())
        try:
            self.proc.stdin.write(json.dumps(request).encode() + b"\n")
            self.proc.stdin.flush()
            reply = json.loads(self.answers.get(timeout=1))
        except (Empty, OSError) as exc:
            self.proc.kill()
            raise Trap("SDK WASM host stopped or timed out") from exc
        if not reply:
            raise Trap("SDK WASM execution failed")
        self.metrics = reply[2] if len(reply)>2 else None
        return reply[0], bytes.fromhex(reply[1])
