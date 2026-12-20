"""Exercise the installed SDK achievements demo without Network credentials."""
import json
from pathlib import Path
import subprocess
import sys
import time

from rpc_smoke import Client


def exercise(client, project):
    call = client.call
    call("project.open", path=str(project.resolve()))
    call("achievements.connection", online=False)

    def state():
        return {row["id"]: row for row in call("achievements.list")["items"]}

    def wait_for(predicate):
        deadline = time.monotonic() + 6
        while not predicate():
            assert time.monotonic() < deadline, state()
            time.sleep(.05)

    op = call("session.start")["operation"]
    client.wait(op, "running")
    wait_for(lambda: state()["five"]["pending"])
    assert state()["start"]["unlocked"]
    for i in range(1, 6):
        call("session.input", operation=op, buttons=16)
        wait_for(lambda: state()["five"]["progress"] == i)
        call("session.input", operation=op, buttons=0)
        time.sleep(.1)
    assert state()["five"]["unlocked"] and state()["five"]["synced"] is None
    assert call("achievements.sync")["code"] == -96
    call("session.stop", operation=op)

    # The demo submits the same unlock and saved absolute progress on startup.
    op = call("session.start")["operation"]
    client.wait(op, "running")

    def reports():
        return [r for r in call("inspector.list", service="achievements")
                if r["action"] in ("progress", "unlock")]

    wait_for(lambda: len([r for r in reports() if r["operation"] == op]) == 2)
    assert sum(r["action"] == "unlock" for r in reports()) == 2
    assert all(r["duplicate"] for r in reports() if r["operation"] == op)
    assert call("achievements.connection", online=True)["applied"] == 2
    assert call("achievements.sync")["applied"] == 0
    assert state()["five"]["synced"] == 5
    call("session.stop", operation=op)
    call("player.select", player=2)
    assert not any(a["unlocked"] for a in state().values())
    assert "Five taps" not in json.dumps(call("inspector.export"))
    call("data.reset")
    call("player.select", player=1)
    assert not any(a["unlocked"] for a in state().values())
    print("Verified SDK achievements, offline replay, reconnect, deduplication and reset")


if __name__ == "__main__":
    with subprocess.Popen(["arclet-studio", "serve", "--stdio"], bufsize=0,
                          stdin=subprocess.PIPE, stdout=subprocess.PIPE) as process:
        try:
            exercise(Client(process), Path(sys.argv[1]))
        finally:
            process.stdin.close()
            assert process.wait(timeout=10) == 0
