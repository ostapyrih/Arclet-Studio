"""Run the stock SDK example and a binary boundary test through installed Core."""
import base64
import json
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import time

from rpc_smoke import Client


def exercise(client, project):
    call = client.call
    call("project.open", path=str(project))
    assert call("core.state")["players"] == [1, 2]

    def read():
        return call("storage.request", action="get", collection="diagnostics", key="device-demo")

    for player in (1, 2):
        call("player.select", player=player)
        assert read()["code"] == 404
        op = call("session.start")["operation"]
        client.wait(op, "running")
        call("session.input", operation=op, buttons=16)
        time.sleep(.15)
        call("session.input", operation=op, buttons=0)
        deadline = time.monotonic() + 5
        while time.monotonic() < deadline:
            rows = [r for r in call("inspector.list", service="storage", player=f"Player {player}")
                    if r["operation"] == op and r["phase"] == "finished"]
            if len(rows) == 3:
                break
            time.sleep(.05)
        call("session.stop", operation=op)
        assert [r["code"] for r in rows] == [404, 204, 200], rows
        body = read()["data"]
        assert base64.b64decode(body).startswith(b"Arclet file payload")
        assert rows[1]["sentBytes"] == rows[2]["receivedBytes"] == len(base64.b64decode(body))
        assert all(r["source"] == "local" for r in rows)
    trace = json.dumps([client.events, call("inspector.export"), call("logs.list")])
    assert all(value not in trace for value in (body, "device-demo", "Arclet file payload"))
    call("data.reset")
    assert read()["code"] == 404
    shutil.copyfile(Path(__file__).with_name("storage_game.cpp"), project / "main.cpp")
    op = call("session.start", frames=600)["operation"]
    client.wait(op, "running")
    assert client.wait(op, "finished")["exitCode"] == 0
    rows = [r for r in call("inspector.list", service="storage") if r["operation"] == op]
    assert [r["code"] for r in rows] in ([204, -95, 200, 204, 404], [204, 200, 200, 204, 404]), rows
    assert rows[0]["sentBytes"] == rows[2]["receivedBytes"] == 8 << 20
    print("Verified SDK Files binary transfer, isolation, cancellation, deletion and reset")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as work, subprocess.Popen(
            ["arclet-studio", "serve", "--stdio"], bufsize=0,
            stdin=subprocess.PIPE, stdout=subprocess.PIPE) as process:
        try:
            exercise(Client(process), shutil.copytree(Path(sys.argv[1]), Path(work) / "files-demo"))
        finally:
            process.stdin.close()
            assert process.wait(timeout=10) == 0
