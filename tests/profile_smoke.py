"""Two clients, one expensive invocation, one transfer and a shared server."""
import os
import json
import subprocess
from arclet_sdk import sdk_root
from rpc_smoke import Client


def exercise(client, project):
    call = client.call
    call("project.open", path=str(project.resolve()))
    run = call("profile.start")["run"]
    call("profile.pause")
    call("profile.resume")
    op = call("session.start", service="runtime", players=[1, 2])["operation"]
    client.wait(op, "running")
    result = client.wait(op, "finished")
    profile = call("profile.read", run=run)
    assert result["exitCode"] == 0, result
    assert profile["stopped"] and not profile["lost"]
    assert any(p["players"]==2 for p in profile["samples"])
    rows = call("inspector.list", service="runtime")
    methods = call("profile.read", rpc="step")["samples"]
    assert len(methods) == 32, len(methods)
    slow = max(methods, key=lambda x:x["serverUs"])
    assert slow["player"] == 1 and slow["instance"] == 1 and slow["serverUs"] > 1000, slow
    assert any(r["requestId"] == slow["requestId"] and r["action"] == "rpc" for r in rows)
    assert slow["clientUs"] >= slow["serverUs"] and slow["queueUs"] >= 0
    assert sum(r["instance"]==2 and r["player"]==1 for r in methods)==8
    assert not any(r["instance"]==2 and r["player"]==2 for r in methods)
    export = json.dumps(call("profile.export"))
    assert not any(k in export for k in ('"step"', '"player"', '"requestId"', 'profile0001'))
    print("Slow call", slow, "summary", profile["summary"])
    again = call("profile.start")["run"]
    op = call("session.start", service="runtime", players=[1, 2])["operation"]
    client.wait(op, "running")
    assert client.wait(op, "finished")["exitCode"] == 0
    comparison = call("profile.compare", before=run, after=again)
    assert comparison["after"]["calls"] == 32
    assert comparison["delta"]["serverUs"]["p95"] is not None
    assert not any(r["replay"] for r in call("profile.read", run=again)["samples"])


if __name__ == "__main__":
    with subprocess.Popen(["arclet-studio", "serve", "--stdio"], bufsize=0,
                          stdin=subprocess.PIPE, stdout=subprocess.PIPE) as process:
        try:
            exercise(Client(process), sdk_root(os.environ.get("ARCLET_SDK_PIN", "0.2.10")) / "sdk/examples/profile-demo")
        finally:
            process.stdin.close()
            assert process.wait(timeout=10) == 0
