"""Drive the stock SDK example through the installed Core protocol, offline."""
import json
from pathlib import Path
import subprocess
import sys
import time

from rpc_smoke import Client


def exercise(client, project):
    call = client.call
    call("project.open", path=str(project.resolve()))
    assert call("core.state")["players"] == [1, 2]
    call("inspector.subscribe")

    def query(action="get", collection="diagnostics", key="device-demo", **options):
        return call("database.request", action=action, collection=collection, key=key, **options)

    original = query()
    assert json.loads(original["document"]) == {"welcome": "Player 1"}
    for player in (1, 2):
        call("player.select", player=player)
        assert json.loads(query()["document"]) == {"welcome": f"Player {player}"}
        operation = call("session.start", display="mono")["operation"]
        client.wait(operation, "running")
        call("session.input", operation=operation, buttons=16)
        time.sleep(.15)
        call("session.input", operation=operation, buttons=0)
        deadline = time.monotonic() + 5
        while time.monotonic() < deadline:
            rows = [r for r in call("inspector.list", service="database", player=f"Player {player}")
                    if r["operation"] == operation and r["phase"] == "finished"]
            if len(rows) >= 3:
                break
            time.sleep(.05)
        call("session.stop", operation=operation)
        assert [(r["action"], r["code"]) for r in rows] == [("get", 200), ("put", 204), ("get", 200)], rows
        assert all(r["source"] == "local" for r in rows)
        assert rows[1]["sentBytes"] == rows[2]["receivedBytes"] > 256
        assert json.loads(query()["document"])["proof"].startswith("Arclet SDK payload")
        print("Verified SDK read, write and readback for player", player)
    call("player.select", player=1)
    assert query("put", schema=1, revision=original["revision"], document="{}")["code"] == 409
    assert query("put", "notice", "news", schema=1, document="{}")["code"] == 403
    trace = json.dumps([client.events, call("inspector.export"), call("logs.list")])
    assert all(value not in trace for value in ("device-demo", "Arclet SDK payload", "diagnostics", "welcome"))
    call("data.reset")
    assert not call("inspector.list")
    assert query() == original


if __name__ == "__main__":
    with subprocess.Popen(["arclet-studio", "serve", "--stdio"], bufsize=0,
                          stdin=subprocess.PIPE, stdout=subprocess.PIPE) as process:
        try:
            exercise(Client(process), Path(sys.argv[1]))
        finally:
            process.stdin.close()
            assert process.wait(timeout=10) == 0
