"""The server code Arclet Network is tested with, on Local Database and Files."""
from contextlib import ExitStack, closing
import json
from pathlib import Path
import os
import shutil
import sqlite3
import tempfile

from arclet_studio.runtime import Runtime, Rejected

READ = {"version": 1, "read": "signedIn"}


def project(folder):
    root = Path(folder).resolve() / "game"
    (root / "server").mkdir(parents=True)
    (root / "studio").mkdir()
    shutil.copyfile(Path(__file__).with_name("fixtures") / "cloud_module.cpp", root / "server/server.cpp")
    (root / "game.json").write_text(json.dumps(dict(
        sdk=os.environ.get("ARCLET_SDK_PIN", "0.2.7"), id="server-smoke", name="Server smoke", version="1.0.0", type="native",
        server="server/server.cpp", sessions=dict(max_players=2, player_create=False, relay=False, wasm=True))))
    for service, scopes in (("database", {"module-own": "private", "module-only": "shared"}), ("storage", {"module-world": "shared"})):
        (root / f"studio/{service}.json").write_text(json.dumps(
            {"collections": {name: dict(scope=scope, rules=READ) for name, scope in scopes.items()}}))
    return root


def without_calls():
    """Server code of an older SDK is refused with one explanation."""
    with tempfile.TemporaryDirectory() as work, ExitStack() as stack:
        root, folder, events = project(work), Path(work), []
        (root / "server/server.cpp").write_text("#include <arclet/server.h>\nint arc_event(int, int, int) { return 0; }\n")
        runtime = Runtime(stack, lambda name, **data: events.append((name, data)), dict(
            root=str(root), media=str(folder / "media"), capacity=2, version="1.0.0", player=1,
            **{name: str(folder / name) for name in ("runtime", "database", "storage")}))
        runtime.service_used(1)
        for nonce in (b"attempt01", b"attempt02"):
            try:
                runtime.rpc(nonce, b"anything", b"")
                raise AssertionError("must refuse")
            except Rejected as refused:
                assert refused.args == (409,)
        logs = [data["text"] for name, data in events if name == "log"]
        assert len(logs) == 1 and "ARC_SERVER_CALL" in logs[0], logs


def main():
    with tempfile.TemporaryDirectory() as work:
        root, folder = project(work), Path(work)
        params = dict(root=str(root), media=str(folder / "media"), capacity=2, version="1.0.0", player=1,
                      **{name: str(folder / name) for name in ("runtime", "database", "storage")})

        def database(sql):
            with closing(sqlite3.connect(params["database"])) as db:  # Windows cannot remove an open file
                return db.execute(sql).fetchall()

        events = []
        for start in (1, 2, 3):
            with ExitStack() as stack:
                runtime = Runtime(stack, lambda name, **data: events.append((name, data)), params)
                if start == 1:
                    answer, replay = runtime.rpc(b"attempt01", b"everything", bytes(64))
                    # 119 is every step passed; below 100 it is the number of the failed one.
                    assert (int.from_bytes(answer, "little"), replay) == (119, False), answer
                    assert runtime.rpc(b"attempt01", b"everything", bytes(64)) == (answer, True)
                    assert database("SELECT owner,body FROM docs WHERE key='nested'") == [(1, b'{"n": 9}')]
                    try:
                        runtime.rpc(b"attempt02", b"refuse", b"")
                        raise AssertionError("no reply must refuse")
                    except Rejected as refused:
                        assert refused.args == (409,)
                    assert not database("SELECT * FROM docs WHERE key='refused'")
                    assert sum(name == "log" for name, _ in events) == 1  # one hint to open a service first
                world = runtime.prepare(b"zone", b"a")
                for _ in range(8):
                    if world.request is not None:
                        runtime.serve(world)
                    runtime.dispatch(world, 3)
                assert world.request is None and runtime.instances
            # Closing the run saved the world, so the next one goes on.
            assert database("SELECT body FROM docs WHERE key='world'") == [(b'{"starts": %d}' % start,)]
    without_calls()
    print("Verified server code on Local Database and Files: a call, a refusal, a replay and a world kept over three runs")


if __name__ == "__main__":
    main()
