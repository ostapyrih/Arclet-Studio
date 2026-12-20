"""Linux acceptance with installed CLI, Core and the pinned SDK. Loopback only."""
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import threading

from rpc_smoke import Client


class Server(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def do_POST(self):
        self.rfile.read(int(self.headers["Content-Length"]))
        if self.server.status == 0:
            return  # Drop the connection.
        if self.server.status == 202:
            self.server.waiting.set()
            self.server.done.wait(10)
            return
        self.send_response(self.server.status)
        self.end_headers()
        self.wfile.write(json.dumps(dict(manifest={}, services={}, listing=dict(assets={}),
                                        revision=1, private="secret-document")).encode())


def exercise(project):
    with tempfile.TemporaryDirectory() as work, ThreadingHTTPServer(("127.0.0.1", 0), Server) as server:
        server.waiting, server.done = threading.Event(), threading.Event()
        threading.Thread(target=server.serve_forever, daemon=True).start()
        path = Path(work)
        # Isolate all credential and draft state. No system keyring access.
        tool = path / "secret-tool"
        token = "a" * 64
        tool.write_text("#!/bin/sh\necho " + token + "\n")
        tool.chmod(0o700)
        root = path / "game"
        shutil.copytree(project, root)
        env = dict(os.environ, HOME=work, PATH=work + os.pathsep + os.environ["PATH"])
        proc = subprocess.Popen(["arclet", "serve", "--stdio"], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                env=env, bufsize=0)
        try:
            client = Client(proc)
            client.call("project.open", path=str(root))
            client.call("environment.set", name="Development")
            client.call("inspector.subscribe")
            for status, reason in [(200, None), (403, "forbidden"), (409, "conflict"),
                                   (0, "disconnected"), (202, "cancelled")]:
                server.status = status
                tags = client.call("project.sync", network=f"http://127.0.0.1:{server.server_port}",
                                   prefer="local")
                if status == 202:
                    assert server.waiting.wait(8)
                    client.call("operation.cancel", operation=tags["operation"])
                while len(client.events) < 3:
                    client.read()
                first, last, terminal = client.events
                client.events.clear()
                exported = client.call("inspector.export")
                row = exported["requests"][-1]
                assert row["reason"] == reason, row
                assert row["requestId"] == first["requestId"] == last["requestId"]
                assert row["environment"] == "Development" and row["player"] == "Developer"
                if status == 200:
                    assert row["sentBytes"] and row["receivedBytes"]
                trace = json.dumps([first, last, terminal, exported, client.call("logs.list")])
                assert all(value not in trace for value in (token, "secret-document", "127.0.0.1", work))
                print(status, row["source"], row["reason"])
            client.call("environment.set", name="Local")
            assert client.call("inspector.list") == []
        finally:
            server.done.set()
            server.shutdown()
            proc.stdin.close()
            proc.wait(timeout=10)
            proc.stdout.close()


if __name__ == "__main__":
    if not sys.platform.startswith("linux"):
        raise SystemExit("This fixture needs Linux")
    exercise(Path(sys.argv[1]))
