"""The services of a game at a glance and what they hold in Local, for the person and an agent."""
from contextlib import closing
import sqlite3

import arclet_sdk as sdk

from .achievements import Achievements, declarations
from .database import ACTIONS, Database, Policy, configuration

ROWS = 200  # per collection in one reply; `count` tells the whole number


def overview(core):
    """Every service Studio knows, whether the game declares it and where a run can use it."""
    root = core.project()
    meta, declared = sdk.metadata(root), core.services(root)
    policy = meta.get("sessions")
    policy = policy if isinstance(policy, dict) else {}
    relay, server = bool(policy.get("relay")), core.features(root)["runtime"]
    rows = [dict(service=name, declared=on, environments=where) for name, on, where in (
        ("database", "database" in declared, ["Local", "Development"]),
        ("storage", "storage" in declared, ["Local", "Development"]),
        ("achievements", bool(declarations(root)), ["Local"]),
        ("matchmaking", relay or server and policy.get("max_players", 0) > 1, ["Local"]),
        ("runtime", server, ["Local"]))]
    return dict(environment=core.environment, services=rows)


def collections(core, service):
    root, storage = core.project(), service == "storage"
    config = configuration(root, service)
    result = []
    database = Database(core.database_path(service), config, storage=storage)
    with closing(database.db) as db:
        for name, spec in config.items():
            policy = Policy(spec, storage)
            items = []
            for owner, key, schema, revision, body, size in db.execute(
                    "SELECT owner,key,schema,revision,CASE WHEN ? THEN NULL ELSE body END,"
                    "CASE WHEN ? THEN body ELSE length(body) END"
                    " FROM docs WHERE name=? ORDER BY owner,key LIMIT ?", (storage, storage, name, ROWS)):
                item = dict(player=owner or None, key=key, schema=schema, revision=revision, bytes=size)
                if not storage:
                    item["document"] = bytes(body).decode()
                items.append(item)
            count = db.execute("SELECT count(*) FROM docs WHERE name=?", (name,)).fetchone()[0]
            result.append(dict(name=name, scope=spec["scope"], schema=policy.schema, count=count,
                               allowed=[a for a in ACTIONS if a in policy.allowed], items=items))
    return dict(collections=result, file=f"studio/{service}.json")


def achievements(core):
    root = core.project()
    titles = {item["id"]: item["title"] for item in sdk.metadata(root).get("achievements", [])}
    store = Achievements(core.database_path("achievements"), declarations(root), core.player)
    with closing(store.db):
        state = store.state()
    return dict(online=state["online"], player=core.player,
                items=[dict(item, title=titles[item["id"]]) for item in state["items"]])


def runtime(core):
    """Records of the server code by player. Their bytes belong to the game, so only sizes are shown."""
    path = core.database_path("runtime")
    policy = sdk.metadata(core.project())["sessions"]
    rows = []
    if path.exists():
        with closing(sqlite3.connect(path)) as db:
            try:
                rows = [dict(player=owner or None, records=count, bytes=size) for owner, count, size in db.execute(
                    "SELECT owner,count(*),sum(length(value)) FROM records GROUP BY owner ORDER BY owner")]
            except sqlite3.OperationalError:
                pass  # the server code has not started yet
    return dict(sessions=policy, stored=rows)


def read(core, service=None):
    if service is None:
        return overview(core)
    core.local()
    row = next((r for r in overview(core)["services"] if r["service"] == service), None)
    if row is None:
        raise ValueError("Unknown service")
    if not row["declared"]:
        raise ValueError("The game does not declare this service")
    if service in ("database", "storage"):
        data = collections(core, service)
    elif service == "achievements":
        data = achievements(core)
    elif service == "runtime":
        data = runtime(core)
    else:
        data = dict(sessions=sdk.metadata(core.project())["sessions"])
    return dict(service=service, **data)
