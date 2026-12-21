"""Bounded service request timeline. Only Core creates events, never RPC clients."""
from collections import deque
from datetime import datetime, timezone
import re
from threading import RLock
from time import monotonic_ns

ACTIONS = {
    "project": ("sync",),
    "database": ("get", "put", "delete"),
    "storage": ("get", "put", "delete"),
    "achievements": ("list", "progress", "unlock", "sync", "connection"),
    "matchmaking": ("join", "leave", "poll", "cancel", "matched", "create", "connect", "relay", "disconnect", "unsupported"),
    "runtime": ("start", "prepare", "join", "connect", "rpc", "packet", "tick", "transfer", "leave", "stop", "unsupported"),
}
# ArcDatabaseApi terminal errors, in ABI order.
SDK = {-100: "unavailable", -99: "busy", -98: "invalid", -97: "no_memory",
       -96: "offline", -95: "cancelled", -94: "protocol"}
HTTP = {400: "invalid", 401: "authentication", 403: "forbidden", 404: "not_found",
        408: "timeout", 409: "conflict", 413: "too_large", 422: "invalid",
        429: "rate_limit", 500: "internal", 502: "gateway", 503: "unavailable", 504: "timeout", 507: "insufficient_storage"}
FAILURES = {"cancelled": "cancelled", "disconnected": "transport", "timeout": "transport",
            "conflict": "sdk", "authentication": "sdk", "invalid": "sdk", "failed": "sdk"}


def outcome(code):
    if type(code) is int and 200 <= code <= 599:
        return ("server", code, None if code < 300 else HTTP.get(code, "server_error"))
    if type(code) is int and code in SDK:
        return ({-95: "cancelled", -96: "transport"}.get(code, "sdk"), code, SDK[code])
    if code == "success":
        return ("adapter", None, None)
    if type(code) is str and code in FAILURES:
        return (FAILURES[code], None, code)
    return ("sdk", None, "failed")


def byte_count(value):
    return value if type(value) is int and 0 <= value < 2**53 else None


class Inspector:
    """One per Core. Retain complete summaries, not a ring of half-requests."""

    def __init__(self, notify):
        self.notify = notify
        self.lock = RLock()
        self.sequence = 0
        self.subscribed = False
        self.pending = {}
        self.history = deque(maxlen=256)

    def subscribe(self, enabled=True):
        if type(enabled) is not bool:
            raise ValueError("Expected boolean enabled")
        with self.lock:
            self.subscribed = enabled
        return enabled

    def clear(self):
        with self.lock:
            self.pending.clear()
            self.history.clear()

    def begin(self, tags, build, service, action, version=None):
        if (service not in ACTIONS or action not in ACTIONS[service]
                or build not in ("draft", "host", "qemu", "usb")
                or tags["environment"] not in ("Local", "Development")
                or type(tags["operation"]) is not int):
            raise ValueError("Invalid inspector context")
        if type(version) is not str or not re.fullmatch(r"[0-9]{1,5}(?:\.[0-9]{1,5}){2}", version):
            version = None
        player = tags["player"]
        if player is not None and (type(player) is not int or player < 1):
            raise ValueError("Expected a Core player alias")
        with self.lock:
            self.sequence += 1
            ident = self.sequence
            record = dict(requestId=ident, operation=tags["operation"], environment=tags["environment"],
                          build=build, buildVersion=version,
                          player=f"Player {player}" if player else "Developer",
                          service=service, action=action, startedAt=datetime.now(timezone.utc).isoformat(),
                          phase="started", sentBytes=None, receivedBytes=None)
            self.pending[ident] = (record, monotonic_ns())
            self.publish(record)
            return ident

    def publish(self, record):
        if self.subscribed:
            self.notify(dict(event="inspector", **record))

    def transfer(self, ident, sent, received):
        with self.lock:
            if ident in self.pending:
                record, _ = self.pending[ident]
                record.update(sentBytes=byte_count(sent), receivedBytes=byte_count(received))

    def finish(self, ident, code, *, achievement=None, queue_state=None, runtime=None):
        with self.lock:
            item = self.pending.pop(ident, None)
            if item is None:  # Late completion after cancellation or reset.
                return
            record, start = item
            if record["service"] == "runtime" and runtime:
                for key in ("instance", "fromInstance", "replay"):
                    if type(runtime.get(key)) in (int, bool):
                        record[key] = runtime[key]
            if record["service"] == "achievements" and achievement:
                for key in ("index", "goal", "progress", "duplicate", "pending", "applied", "online"):
                    if type(achievement.get(key)) in (int, bool):
                        record[key] = achievement[key]
            if record["service"] == "matchmaking" and queue_state in ("waiting", "assigned", "cancelled", "expired", "ended"):
                record["state"] = queue_state
            source, status, reason = outcome(code)
            if source == "server" and record["environment"] == "Local" and record["service"] in ("database", "storage", "achievements", "matchmaking", "runtime"):
                source = "local"
            record.update(phase="finished", durationUs=(monotonic_ns() - start) // 1000,
                          source=source, code=status, ok=reason is None, reason=reason)
            self.history.append(record)
            self.publish(record)

    def records(self, player=None, service=None):
        if service is not None and (type(service) is not str or service not in ACTIONS):
            raise ValueError("Unknown inspector service")
        if player is not None and type(player) is not str:
            raise ValueError("Expected player alias")
        with self.lock:
            rows = list(self.history) + [entry[0] for entry in self.pending.values()]
            return [row.copy() for row in rows if (player is None or row["player"] == player)
                    and (service is None or row["service"] == service)]

    def export(self, player=None, service=None):
        return dict(schema=1, requests=self.records(player, service))
