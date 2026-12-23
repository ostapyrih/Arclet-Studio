"""Run an SDK client, actual server WASM and two Local UDP admissions."""
import os
import json
import subprocess

from arclet_sdk import sdk_root
from rpc_smoke import Client


def exercise(client, project):
    call = client.call
    call("project.open", path=str(project.resolve()))
    op = call("session.start", service="runtime")["operation"]
    client.wait(op, "running")
    result = client.wait(op, "finished")
    rows = call("inspector.list", service="runtime")
    print([(r["action"], r["code"], r.get("instance")) for r in rows])
    assert result["exitCode"] == 0, result
    assert all(r["player"] == "Player 1" and r["environment"] == "Local" and
               r["buildVersion"] == "0.1.0" and r["operation"] == op for r in rows)
    for action in ("start", "connect", "tick", "packet", "stop"):
        assert [r["instance"] for r in rows if r["action"] == action] == [1, 2]
    assert [r["replay"] for r in rows if r["action"] == "rpc"] == [False, True]
    denied, moved = [r for r in rows if r["action"] == "transfer"]
    assert denied["code"] == 403 and denied["instance"] == 1
    assert moved["ok"] and moved["fromInstance"] == 1 and moved["instance"] == 2
    export = json.dumps(call("inspector.export"))
    assert not any(word in export for word in ("demo0001", "increment", "zone", "ticket"))
    print("Verified Local WASM RPC replay, rejected transfer, UDP handoff and shutdown")


if __name__ == "__main__":
    with subprocess.Popen(["arclet-studio", "serve", "--stdio"], bufsize=0,
                          stdin=subprocess.PIPE, stdout=subprocess.PIPE) as process:
        try:
            exercise(Client(process), sdk_root(os.environ.get("ARCLET_SDK_PIN", "0.2.10")) / "sdk/examples/runtime-demo")
        finally:
            process.stdin.close()
            assert process.wait(timeout=10) == 0
