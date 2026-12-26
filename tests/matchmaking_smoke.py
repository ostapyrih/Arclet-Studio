"""Run two SDK game processes with a private Local queue and UDP relay."""
import os
from pathlib import Path
import subprocess
import time

from arclet_sdk import sdk_root
from rpc_smoke import Client


def exercise(client, project):
    call = client.call
    call("project.open", path=str(project.resolve()))
    op = call("session.start", players=[1, 2])["operation"]
    screens = client.wait(op, "running")["clients"]
    assert [s["player"] for s in screens] == [1, 2]
    assert len({s["media"] for s in screens if Path(s["media"]).exists()}) == 2

    def tap(player, mask):
        call("session.input", operation=op, player=player, buttons=mask)
        time.sleep(.15)
        call("session.input", operation=op, player=player, buttons=0)
        time.sleep(.08)

    def wait(player, action, count=1):
        deadline = time.monotonic() + 8
        while True:
            rows = call("inspector.list", service="matchmaking", player=f"Player {player}")
            matches = [r for r in rows if r["action"] == action and r["phase"] == "finished"]
            if len(matches) >= count:
                assert matches[-1]["ok"] and matches[-1]["source"] == "local"
                return matches[-1]
            assert time.monotonic() < deadline, rows[-5:]
            time.sleep(.05)

    tap(1, 16)
    assert wait(1, "poll")["state"] == "waiting"
    tap(1, 32)
    assert wait(1, "cancel")["state"] == "cancelled"
    tap(1, 16)
    wait(1, "join", 2)
    tap(2, 16)
    wait(2, "create")
    for p in (1, 2):
        for action in ("matched", "connect", "relay"):
            wait(p, action)
    # Leave only becomes available when the game sees its peer acknowledge receipt.
    time.sleep(.5)
    tap(2, 32)
    wait(2, "leave")
    wait(1, "disconnect")
    rows = call("inspector.export")["requests"]
    assert all(r["ok"] and r["operation"] == op for r in rows)
    call("session.stop", operation=op)
    assert not any(Path(s["media"]).exists() for s in screens)
    print("Verified Local queue cancellation, assignment, two-way UDP and leave")


if __name__ == "__main__":
    with subprocess.Popen(["arclet-studio", "serve", "--stdio"], bufsize=0,
                          stdin=subprocess.PIPE, stdout=subprocess.PIPE) as process:
        try:
            exercise(Client(process), sdk_root(os.environ.get("ARCLET_SDK_PIN", "0.2.11")) / "sdk/examples/queue-demo")
        finally:
            process.stdin.close()
            assert process.wait(timeout=10) == 0
