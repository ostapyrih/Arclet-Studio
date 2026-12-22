"""Bounded Local and exact-build Development runtime captures."""
from collections import defaultdict, deque
from contextlib import suppress
import json
import math
import re
from threading import RLock
import time
from urllib.error import HTTPError

import arclet_sdk as sdk

FIELDS = ("atMs", "generation", "instance", "players", "memoryBytes", "cpuUs", "serverUs",
          "queueUs", "inBytes", "outBytes", "clientUs", "requestId", "player")
ACTIONS = ("start", "join", "leave", "packet", "tick", "rpc", "stop")
LIMIT = 4096


def remote(run, action, method=None):
    try:
        from arclet_cli.developer_cli import CredentialStore, origin, post
    except ImportError as exc:
        raise ValueError("Install Arclet CLI for Development profiling") from exc
    base = origin(run.network)
    token = CredentialStore(base).read()
    if not token:
        raise ValueError("Run arclet login for this Network origin")
    body = dict(action=action, version=run.version, buildSHA512=run.digest,
                capture=run.capture, after=run.cursor, method=method or "")
    try:
        with post(base, "/api/v1/developer/runtime/" + run.game + "/profile",
                  json.dumps(body).encode(), Authorization="Bearer " + token) as response:
            result = json.loads(response.read(2 << 20))
    except HTTPError as exc:
        raise ValueError(f"Development profiler HTTP {exc.code}") from None
    except (OSError, ValueError):
        raise ValueError("Development profiler unavailable") from None
    if not isinstance(result, dict):
        raise ValueError("Invalid Development capture")
    return result


def distribution(values):
    data = sorted(v for v in values if v is not None)
    return {name: data[math.ceil(len(data)*pct/100)-1] if data else None
            for name, pct in (("p50", 50), ("p95", 95), ("p99", 99), ("max", 100))}


def total(rows, key):
    values = [r[key] for r in rows if r[key] is not None]
    return sum(values) if values else None


def peak(rows, key):
    return max((r[key] for r in rows if r[key] is not None), default=None)


def summary(rows):
    calls = [r for r in rows if r["action"] == "rpc"]
    ticks = [r for r in rows if r["action"] == "tick" and r["serverUs"] is not None]
    return dict(calls=len(calls), errors=sum(r["failed"] for r in rows),
                cpuUs=total(rows, "cpuUs"), peakBytes=peak(rows, "memoryBytes"),
                inBytes=total(rows, "inBytes"), outBytes=total(rows, "outBytes"),
                tickUs=peak(ticks, "serverUs"), overBudget=sum(r["serverUs"] > 5000 for r in ticks),
                **{k: distribution(r[k] for r in calls) for k in ("clientUs", "queueUs", "serverUs")})


class Run:
    def __init__(self, number, env, root, network, digest):
        meta = sdk.metadata(root)
        self.number, self.env = number, env
        self.game = sdk.game_id(meta["id"])
        self.version_text = meta["version"]
        self.rows = deque(maxlen=LIMIT)
        self.paused = self.stopped = False
        self.lost = self.cursor = 0
        self.capture = ""
        self.network, self.digest = network, digest
        self.operation = None
        self.last = {}
        if env == "Development":
            if not isinstance(network, str) or not re.fullmatch("[0-9a-f]{128}", digest or ""):
                raise ValueError("Specify network and exact buildSHA512")
            major, minor, patch = map(int, self.version_text.split("."))
            self.version = major << 16 | minor << 8 | patch
            self.fetch("start")
        elif network is not None or digest is not None:
            raise ValueError("Local captures do not use Network")

    def fetch(self, action):
        reply = remote(self, action)
        if (not isinstance(reply.get("points"), list) or type(reply.get("cursor")) is not int
                or type(reply.get("lost")) is not int or not isinstance(reply.get("capture"), str)
                or self.capture and reply["capture"] != self.capture):
            raise ValueError("Invalid Development profile")
        self.capture = reply["capture"]
        self.cursor = reply["cursor"]
        self.lost += reply["lost"]
        for point in reply["points"]:
            self.add(point, force=True)

    def add(self, data, force=False):
        if self.stopped or self.paused and not force or data.get("action") not in ACTIONS:
            return
        row = {k: data[k] if type(data.get(k)) is int and 0 <= data[k] < 2**53 else None for k in FIELDS}
        if row["atMs"] is None or row["instance"] is None:
            return
        row.update(action=data["action"], failed=data.get("failed") is True, replay=data.get("replay") is True)
        if row["action"] == "rpc":
            name = data.get("method")
            if not isinstance(name, str) or not re.fullmatch("[a-zA-Z0-9_-]{1,24}", name):
                return
            row["method"] = name
            self.last[row["player"]] = row
        if len(self.rows) == LIMIT:
            self.lost += 1
        self.rows.append(row)

    def report(self, instance=None, startMs=0, endMs=None, rpc=None, anonymous=False):
        if (type(startMs) is not int or startMs < 0 or endMs is not None and
                (type(endMs) is not int or endMs <= startMs) or instance is not None and
                (type(instance) is not int or instance < 0) or rpc is not None and not isinstance(rpc, str)):
            raise ValueError("Invalid profile selection")
        rows, series, methods = [], defaultdict(list), defaultdict(list)
        aliases, names = {}, {}
        for point in sorted(self.rows, key=lambda p: p["atMs"]):
            if instance is not None and point["instance"] != instance:
                continue
            if point["atMs"] < startMs or endMs is not None and point["atMs"] >= endMs:
                continue
            if rpc is not None and point.get("method") != rpc:
                continue
            row = point.copy()
            if anonymous:
                for key in ("requestId", "player"):
                    row.pop(key)
                row["instance"] = aliases.setdefault(row["instance"], len(aliases)+1)
                if "method" in row:
                    row["method"] = names.setdefault(row["method"], f"rpc{len(names)+1}")
            rows.append(row)
            series[row["instance"], row["generation"], row["atMs"]//1000].append(row)
            if "method" in row:
                methods[row["method"]].append(row)
        timeline = []
        for (ident, generation, second), bucket in sorted(series.items()):
            item = summary(bucket)
            item.update(instance=ident, generation=generation, atMs=second*1000,
                        players=bucket[-1]["players"], memoryBytes=bucket[-1]["memoryBytes"],
                        started=any(p["action"]=="start" for p in bucket))
            timeline.append(item)
        return dict(schema=1, run=self.number, environment=self.env, paused=self.paused, stopped=self.stopped,
                    operation=None if anonymous else self.operation, buildVersion=self.version_text,
                    cpuScope="Node process during WASM" if self.env == "Local" else "WASM worker thread",
                    lost=self.lost, summary=summary(rows), series=timeline, samples=rows,
                    methods={name: summary(group) for name, group in methods.items()})


class Profiler:
    def __init__(self, core):
        self.core = core
        self.lock = RLock()
        self.runs = {}
        self.number = 0

    def clear(self):
        run = self.active()
        if run and run.env == "Development":
            # Credentials may have expired. Network also bounds orphaned runs by TTL.
            with suppress(ValueError, OSError):
                remote(run, "stop")
        with self.lock:
            self.runs.clear()

    def active(self):
        run = self.runs.get(self.number)
        return run if run and not run.stopped else None

    def start(self, network=None, buildSHA512=None):
        self.core.idle()
        if self.active():
            raise ValueError("Stop the current capture first")
        if self.core.environment == "Development" and network is None and buildSHA512 is None:
            network, buildSHA512 = self.core.account.released(self.core.project())
        run = Run(self.number+1, self.core.environment, self.core.project(), network, buildSHA512)
        self.number += 1
        if run.env == "Development":
            self.core.number += 1
            run.operation = self.core.number
        with self.lock:
            self.runs[self.number] = run
            if len(self.runs) > 4:
                del self.runs[min(self.runs)]
        return dict(run=self.number)

    def list(self):
        with self.lock:
            return dict(runs=[dict(
                run=run.number, environment=run.env, operation=run.operation, buildVersion=run.version_text,
                paused=run.paused, stopped=run.stopped, calls=sum(p["action"] == "rpc" for p in run.rows),
                durationMs=max((p["atMs"] for p in run.rows), default=0)) for run in self.runs.values()])

    def control(self, action):
        run = self.active()
        if not run:
            raise ValueError("No active capture")
        if run.env == "Development":
            try:
                run.fetch(action)
            except (OSError, ValueError):
                if action == "stop":
                    run.stopped = True
                raise
        with self.lock:
            run.stopped = action == "stop"
            run.paused = action == "pause"
        return dict(run=run.number, stopped=run.stopped, paused=run.paused)

    def probe(self, rpc):
        run = self.active()
        if not run or run.env != "Development" or run.paused or not isinstance(rpc,str) or not re.fullmatch("[A-Za-z0-9_-]{1,24}",rpc):
            raise ValueError("Select an RPC in an active Development capture")
        tags = dict(environment=run.env, operation=run.operation, player=None)
        ident = self.core.inspector.begin(tags, "host", "runtime", "rpc", run.version_text)
        before = time.monotonic_ns()
        try:
            point = remote(run, "probe", rpc)
            if point.get("action") != "rpc":
                raise ValueError("Invalid probe")
        except Exception:
            self.core.inspector.finish(ident, "disconnected")
            raise
        point.update(method=rpc, clientUs=(time.monotonic_ns()-before)//1000, requestId=ident, instance=0)
        run.add(point)
        self.core.inspector.finish(ident, 422 if point.get("failed") else 200, runtime=point)
        return dict(requestId=ident)

    def read(self, run=None, instance=None, startMs=0, endMs=None, rpc=None, anonymous=False):
        if run is not None and type(run) is not int:
            raise ValueError("Invalid run")
        item = self.runs.get(self.number if run is None else run)
        if not item:
            raise ValueError("Unknown capture")
        if item.env == "Development" and not item.stopped:
            item.fetch("read")
        with self.lock:
            return item.report(instance, startMs, endMs, rpc, anonymous)

    def export(self, run=None, instance=None, startMs=0, endMs=None, rpc=None):
        return self.read(run, instance, startMs, endMs, rpc, True)

    def compare(self, before, after, instance=None, startMs=0, endMs=None, rpc=None):
        a,b = [self.read(i, instance, startMs, endMs, rpc)["summary"] for i in (before,after)]
        def delta(x,y):
            if isinstance(x,dict):
                return {k:delta(x[k],y[k]) for k in x}
            return y-x if x is not None and y is not None else None
        return dict(before=a, after=b, delta=delta(a,b))
