"""Isolated Local WASM host. One engine process per Studio operation."""
import json
from pathlib import Path
from queue import Queue, Empty
import shutil
import subprocess
from threading import Thread

import arclet_sdk as sdk


class Trap(ValueError):
    pass


class Engine:
    def __init__(self, stack, params):
        root = Path(params["root"])
        source = (root / sdk.metadata(root)["server"]).resolve()
        if not source.is_relative_to(root / "server") or source.suffix != ".cpp":
            raise ValueError("Invalid game.json: expected a C++ source in server/")
        if not all(shutil.which(tool) for tool in ("clang++", "wasm-ld", "node")):
            raise ValueError("SDK Local Runtime requires clang++, wasm-ld and Node.js on PATH")
        # Use the same freestanding ABI and memory ceiling as SDK build_game.py.
        wasm = Path(params.get("clients", [params])[0]["media"]).with_name("server.wasm")
        subprocess.run(["clang++", "--target=wasm32", "-mbulk-memory", "-Oz", "-nostdlib",
                        "-fno-exceptions", "-fno-rtti", "-I" + str(sdk.Project.open(root).sdk / "sdk/include"),
                        "-Wl,--no-entry,--strip-all,--max-memory=262144",
                        "-Wl,--export-if-defined=arc_instance,--export-if-defined=arc_transfer",
                        source, "-o", wasm], check=True, stdout=subprocess.DEVNULL)
        if wasm.stat().st_size > 65536:
            raise ValueError("SDK WASM exceeds 64 KiB")
        self.profile = params.get("profileRuntime", False)
        self.metrics = None
        self.proc = stack.enter_context(subprocess.Popen(
            ["node", Path(__file__).with_name("runtime.cjs"), wasm],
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
            state, exports = json.loads(self.answers.get(timeout=5)) or (None, [])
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
