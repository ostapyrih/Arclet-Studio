"""Declared Local achievements and an isolated replica for reconnect tests."""
from contextlib import contextmanager, closing
import mmap
from pathlib import Path
import re
import sqlite3
import struct

import arclet_sdk as sdk


def declarations(root):
    return checked(sdk.metadata(root).get("achievements", []))


def checked(items):
    if not isinstance(items, list):
        raise ValueError("Expected a list of achievements")
    goals = {}
    for item in items:
        if not isinstance(item, dict):
            raise ValueError("Invalid achievement")
        code, goal = item.get("id"), item.get("goal", 1)
        title = item.get("title")
        if (not isinstance(code, str) or not re.fullmatch("[a-z][a-z0-9_]{0,23}", code)
                or not isinstance(title, str) or not title.strip() or not title.isprintable()
                or len(title.encode()) > 48 or code in goals or type(goal) is not int or not 1 <= goal <= 2147483647):
            raise ValueError("Invalid achievement ID or goal")
        goals[code] = goal
    return goals


class Achievements:
    def __init__(self, path, goals, player):
        self.goals = goals
        self.player = player
        self.db = sqlite3.connect(path)
        with self.db:
            self.db.execute("""CREATE TABLE IF NOT EXISTS awards(
                player INTEGER, code TEXT, goal INTEGER, progress INTEGER, synced INTEGER,
                PRIMARY KEY(player,code))""")
            self.db.execute("CREATE TABLE IF NOT EXISTS connection(player INTEGER PRIMARY KEY, online INTEGER)")
            self.db.execute("INSERT OR IGNORE INTO connection VALUES(?,1)", (player,))

    def online(self):
        return bool(self.db.execute("SELECT online FROM connection WHERE player=?", (self.player,)).fetchone()[0])

    def report(self, code, goal, value):
        if (not isinstance(code, str) or self.goals.get(code) != goal or type(goal) is not int
                or type(value) is not int or not 0 <= value <= goal):
            return -1, {}
        with self.db:
            self.db.execute("BEGIN IMMEDIATE")
            row = self.db.execute("SELECT goal,progress,synced FROM awards WHERE player=? AND code=?",
                                  (self.player, code)).fetchone()
            if row and row[0] != goal:
                return -1, {}
            prior = row[1] if row else -1
            changed = value > prior
            progress = max(prior, value)
            synced = progress if self.online() else row[2] if row else None
            if changed:
                self.db.execute("INSERT OR REPLACE INTO awards VALUES(?,?,?,?,?)",
                                (self.player, code, goal, progress, synced))
            return int(changed and progress == goal), dict(
                index=list(self.goals).index(code), progress=progress, goal=goal,
                duplicate=not changed, pending=synced != progress)

    def state(self, *, online=None, sync=False):
        with self.db:
            self.db.execute("BEGIN IMMEDIATE")
            if online is not None:
                self.db.execute("UPDATE connection SET online=? WHERE player=?", (online, self.player))
            connected = self.online()
            rows = {code: (goal, value, synced) for code, goal, value, synced in self.db.execute(
                "SELECT code,goal,progress,synced FROM awards WHERE player=?", (self.player,))}
            items = []
            applied = 0
            for code, goal in self.goals.items():
                previous, progress, synced = rows.get(code, (goal, 0, None))
                if previous != goal:
                    raise ValueError("Achievement goal changed. Reset Local data first.")
                if code in rows and sync and connected and progress != synced:
                    self.db.execute("UPDATE awards SET synced=progress WHERE player=? AND code=?", (self.player, code))
                    applied += 1
                    synced = progress
                items.append(dict(id=code, progress=progress, goal=goal, unlocked=progress == goal,
                                  pending=code in rows and progress != synced, synced=synced))
            return dict(online=connected, applied=applied, items=items)


@contextmanager
def bridge(params, args, emit):
    if "awards" not in params:
        yield None
        return
    path = Path(params["media"]).with_name("achievements")
    args.extend(["--studio-achievements", str(path)])
    store = Achievements(params["awards"], declarations(Path(params["root"])), params["player"])
    with closing(store.db), path.open("x+b") as file:
        file.truncate(64)
        with mmap.mmap(file.fileno(), 64) as slot:
            def pump():
                if slot[0] != 1:
                    return
                goal, progress, raw = struct.unpack_from("<II24s", slot, 4)
                code = raw.rstrip(b"\x00").decode("ascii", "replace")
                status, fields = store.report(code, goal, progress)
                emit("achievement", status=status, **fields)
                struct.pack_into("<i", slot, 36, status)
                slot[0] = 2
            yield pump
