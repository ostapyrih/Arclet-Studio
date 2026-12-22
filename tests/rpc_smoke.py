"""Installed Core acceptance. Pass a trusted SDK 0.2.x project, optionally --native."""
import argparse
import json
import mmap
from pathlib import Path
import os
from arclet_studio.platform_io import pipe_read
import shutil
import struct
import subprocess
import tempfile
import time


class Client:
    def __init__(self, process):
        self.process = process
        self.events = []
        self.ident = 0

    def read(self):
        first = pipe_read(self.process.stdout, 1, 100)
        if not first:
            raise TimeoutError("Studio stopped responding")
        msg = json.loads(first + self.process.stdout.readline())
        if "method" in msg:
            self.events.append(msg["params"])
            if msg["params"]["event"] not in ("profile", "log", "devices"):
                print(msg["params"]["operation"], msg["params"]["event"], flush=True)
        return msg

    def call(self, method, **params):
        self.ident += 1
        self.process.stdin.write(json.dumps(dict(jsonrpc="2.0", id=self.ident, method=method, params=params)).encode() + b"\n")
        while "id" not in (msg := self.read()):
            pass
        assert msg["id"] == self.ident and "result" in msg, msg
        return msg["result"]

    def wait(self, operation, event):
        while True:
            for msg in self.events:
                if msg.get("operation") == operation and msg["event"] not in ("profile", "log"):
                    assert msg["event"] == event, msg
                    self.events.remove(msg)
                    return msg
            self.read()


def exercise(client, project, native):
    call = client.call
    assert call("core.info")["protocol"] == "1.0"
    pin = call("project.open", path=str(project))["sdk"]
    assert pin in call("sdk.list")
    call("sdk.select", version=pin)
    assert call("project.validate")["abi"] == [1, 0]
    print(call("devices.list"), flush=True)
    console = call("devices.create", hardware="h1")["id"]
    job = call("session.start")["operation"]
    call("operation.cancel", operation=job)
    client.wait(job, "cancelled")
    for display in ("mono", "color"):
        job = call("session.start", display=display)["operation"]
        info = client.wait(job, "running")
        media = Path(info["media"])
        with media.open("rb") as file, mmap.mmap(file.fileno(), 0, access=mmap.ACCESS_READ) as buf:
            pixels = info["width"] * info["height"] * 2
            seq = struct.unpack_from("=I", buf)[0]
            call("session.input", operation=job, buttons=16)
            time.sleep(.25)
            current, buttons = struct.unpack_from("=II", buf)
            assert current > seq and buttons == 16
            offset = 8 + (current & 1) * (8 + pixels + 16384)
            ms, count = struct.unpack_from("=II", buf, offset)
            assert ms and 0 < count <= 4096 and any(buf[offset+8:offset+8+pixels])
        if display == "mono":
            call("environment.set", name="Development")
            assert not call("logs.list")
            call("environment.set", name="Local")
        else:
            call("session.stop", operation=job)
        client.wait(job, "cancelled")
        assert not media.exists()
    if native or os.environ.get("ARCLET_TOOLCHAIN"):
        job = call("project.build")["operation"]
        assert Path(client.wait(job, "finished")["package"]).exists()
    if native:
        job = call("session.start", target="qemu", device=console)["operation"]
        client.wait(job, "running")
        time.sleep(1)
        call("session.input", operation=job, key="Q")
        assert client.wait(job, "finished")["exitCode"] == 0
    call("devices.remove", id=console)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("project", type=Path)
    parser.add_argument("--native", action="store_true")
    args = parser.parse_args()
    with tempfile.TemporaryDirectory() as work:
        project = Path(work) / args.project.name
        shutil.copytree(args.project, project, ignore=shutil.ignore_patterns("build"))
        with subprocess.Popen(["arclet-studio", "serve", "--stdio"], bufsize=0,
                              stdin=subprocess.PIPE, stdout=subprocess.PIPE) as process:
            try:
                exercise(Client(process), project, args.native)
            finally:
                process.stdin.close()
                assert process.wait(timeout=10) == 0
        # Desktop launchers can terminate Core before closing stdin.
        with subprocess.Popen(["arclet-studio", "serve", "--stdio"], bufsize=0,
                              stdin=subprocess.PIPE, stdout=subprocess.PIPE) as process:
            client = Client(process)
            client.call("project.open", path=str(project))
            job = client.call("session.start")["operation"]
            media = Path(client.wait(job, "running")["media"])
            if os.name == "nt":
                # TerminateProcess cannot run signal handlers.
                process.stdin.close()
                assert process.wait(timeout=10) == 0
            else:
                process.terminate()
                assert process.wait(timeout=10) == 130
            assert not media.exists()


if __name__ == "__main__":
    main()
