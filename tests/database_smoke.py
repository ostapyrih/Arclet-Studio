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
    news = query(collection="notice", key="news")
    # The same order, codes and reasons are expected from a real Development build.
    owner = [("put", 204, None), ("get", 200, None), ("put", 204, None), ("put", 409, "conflict"),
             ("get", 200, None), ("delete", 204, None), ("get", 404, "not_found")]
    reader = [("get", 200, None), ("put", 403, "forbidden"), ("get", 200, None)]
    for player, button, expected in ((1, 16, owner), (2, 32, reader), (1, 16, owner)):
        call("player.select", player=player)
        assert json.loads(query()["document"]) == {"welcome": f"Player {player}"}
        operation = call("session.start", display="mono")["operation"]
        client.wait(operation, "running")
        call("session.input", operation=operation, buttons=button)
        time.sleep(.15)
        call("session.input", operation=operation, buttons=0)
        deadline = time.monotonic() + 10
        while time.monotonic() < deadline:
            rows = [r for r in call("inspector.list", service="database", player=f"Player {player}")
                    if r["operation"] == operation and r["phase"] == "finished"]
            if len(rows) >= len(expected):
                break
            time.sleep(.05)
        time.sleep(.2)  # a finished run must not send anything else
        rows = [r for r in call("inspector.list", service="database") if r["operation"] == operation]
        call("session.stop", operation=operation)
        assert [(r["action"], r["code"], r["reason"]) for r in rows] == expected, rows
        assert all(r["source"] == "local" for r in rows)
        if expected is owner:
            assert rows[0]["sentBytes"] == rows[1]["receivedBytes"] > 256
            assert rows[2]["sentBytes"] == rows[4]["receivedBytes"]
        print("Verified SDK sequence", expected, "for player", player)
    assert query(collection="notice", key="news") == news
    call("player.select", player=1)
    assert query("put", schema=1, revision=original["revision"], document="{}")["code"] == 204
    assert query("put", schema=1, revision=original["revision"], document="{}")["code"] == 409
    assert query("put", "notice", "news", schema=1, document="{}")["code"] == 403
    trace = json.dumps([client.events, call("inspector.export"), call("logs.list")])
    assert all(value not in trace for value in ("device-demo", "run-", "Arclet SDK payload", "diagnostics", "welcome"))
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
