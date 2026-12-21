"""Local managed instances and account RPC for a single host game."""
from dataclasses import dataclass, field
import hashlib
import hmac
import re
import secrets
import sqlite3
import struct
import time
import unicodedata

from .matchmaking import LocalTransport, Seat
from .wasm import Engine, Trap


@dataclass
class Instance:
    ident: int
    code: bytes = field(default_factory=lambda: secrets.token_hex(6).encode())
    seat: Seat | None = None
    reported: set = field(default_factory=set)


def response(result=b"", key=b""):
    return struct.pack("<i184s65s256s", 200, result, key, b"127.0.0.1")


class Rejected(Exception):
    pass


class Runtime(LocalTransport):
    def __init__(self, stack, emit, params):
        super().__init__(stack, emit)
        self.engine = Engine(stack, params)
        self.player = params["player"]
        self.capacity = params["capacity"]
        self.version = params["version"]
        self.instances = {}
        self.active = self.pending = None
        self.serial = 0
        self.tick = time.monotonic()
        self.db = sqlite3.connect(params["runtime"])
        stack.callback(self.db.close)
        self.db.executescript("""
            CREATE TABLE IF NOT EXISTS records(owner INTEGER, method BLOB, value BLOB, PRIMARY KEY(owner,method));
            CREATE TABLE IF NOT EXISTS receipts(player INTEGER, nonce BLOB, digest BLOB, value BLOB,
                created INTEGER, PRIMARY KEY(player,nonce));
        """)

    def event(self, action, instance=None, code=200, **details):
        self.emit("runtime", action=action, code=code, instance=instance.ident if instance else None, **details)

    def rpc(self, nonce, method, data):
        if not re.fullmatch(rb"[A-Za-z0-9_-]{8,12}", nonce) or len(data) > 64:
            raise Rejected(409)
        digest = hashlib.sha256(self.version.encode() + b"/" + method + b"/" + data).digest()
        with self.db:
            self.db.execute("DELETE FROM receipts WHERE created < ?", (int(time.time()) - 86400,))
            previous = self.db.execute("SELECT digest,value FROM receipts WHERE player=? AND nonce=?",
                                       (self.player, nonce)).fetchone()
            if previous:
                if previous[0] != digest:
                    raise Rejected(409)
                return previous[1], True
            if self.db.execute("SELECT count(*) FROM receipts WHERE player=?", (self.player,)).fetchone()[0] >= 4096:
                raise Rejected(409)
            owner = 0 if method.startswith(b"shared_") else self.player
            row = self.db.execute("SELECT value FROM records WHERE owner=? AND method=?", (owner, method)).fetchone()
            if not row and self.db.execute("SELECT count(*) FROM records WHERE owner=?", (owner,)).fetchone()[0] >= 512:
                raise Rejected(409)
            old = row[0] if row else b""
            frame = struct.pack("<Q25sBB64s128s3x", self.player, method, len(data), len(old), data, old)
            size, answer = self.engine.call(0, "arc_rpc", data=frame)
            if size is None or not 0 <= size <= 128:
                raise Rejected(409)
            self.db.execute("INSERT OR REPLACE INTO records VALUES (?,?,?)", (owner, method, answer))
            self.db.execute("INSERT INTO receipts VALUES (?,?,?,?,?)",
                            (self.player, nonce, digest, answer, int(time.time())))
            return answer, False

    def hook(self, inst, name, *args, data=b""):
        result, _ = self.engine.call(inst.ident, name, *args, data=data)
        if result != 1 and (result is not None or name == "arc_transfer"):
            raise Rejected(403)

    def prepare(self, template, key):
        pair = template, key
        if pair not in self.instances:
            if len(self.instances) >= 8:
                raise Rejected(429)
            self.serial += 1
            inst = Instance(self.serial)
            try:
                self.engine.call(inst.ident, "start")
                self.hook(inst, "arc_instance", len(key), data=key)
                self.hook(inst, "arc_init", self.capacity)
            except (Rejected, Trap):
                self.engine.call(inst.ident, "drop")
                raise
            self.instances[pair] = inst
            self.event("start", inst)
        return self.instances[pair]

    def exchange(self, player, data):
        # The simulator confirms the candidate only after receiving a valid UDP welcome.
        if len(data) == 8:
            if self.pending and self.pending.seat.address and struct.unpack("<Q", data)[0] == self.pending.ident:
                old, self.active, self.pending = self.active, self.pending, None
                if old:
                    self.event("transfer", self.active, fromInstance=old.ident)
                    self.detach(old)
                self.event("connect", self.active)
            return None
        kind = data[4] if len(data) >= 92 else 0
        action = {12: "rpc", 27: "prepare", 28: "join", 29: "transfer", 7: "leave"}.get(kind, "unsupported")
        target = None
        try:
            if kind == 7 and len(data) == 92:
                if not self.active or data[8:21].split(b"\0")[0] != self.active.code:
                    raise Rejected(404)
                self.detach(self.active)
                return response()
            if kind not in (12, 27, 28, 29) or len(data) != 92 + (data[5] if kind == 12 else 65):
                raise Rejected(400)
            code = data[8:21].split(b"\0")[0]
            name = data[21:46].split(b"\0")[0]
            if not re.fullmatch(rb"[A-Za-z0-9_-]{1,24}", name):
                raise Rejected(400)
            if kind == 12:
                self.emit("runtime.begin", action="rpc")
                answer, replay = self.rpc(code, name, data[92:])
                self.event("rpc", self.active, replay=replay, sent=len(data)-92, received=len(answer))
                return response(struct.pack("<I13sBB", 0, b"", len(answer), 0) + answer)
            key = data[92:].split(b"\0")[0]
            text = key.decode()
            if not 1 <= len(key) <= 64 or text != text.strip() or any(unicodedata.category(c) == "Cc" for c in text):
                raise Rejected(400)
            if kind == 29:
                if not self.active or self.active.code != code:
                    raise Rejected(403)
                dest = name + b"\0" + key
                self.hook(self.active, "arc_transfer", player, len(dest), data=dest)
            elif kind == 28 and self.active and self.instances.get((name, key)) is not self.active:
                raise Rejected(409)
            target = self.prepare(name, key)
            if kind == 27:
                self.event("prepare", target)
                return response(struct.pack("<Q", target.ident))
            if target is not self.active:
                self.hook(target, "arc_accept", player, 0, data=b"\0")
                if self.pending:
                    self.detach(self.pending)
                self.pending = target
                target.seat = Seat(player, 0)
                self.deadline = time.monotonic() + 4
            self.event("join", target)
            return response(struct.pack("<Q13s3x", target.ident, target.code), target.seat.key.hex().encode())
        except (UnicodeError, Rejected, Trap) as err:
            status = err.args[0] if isinstance(err, Rejected) else 400 if isinstance(err, UnicodeError) else 500
            self.event(action, target or self.active, status)
            return struct.pack("<i", status)

    def send(self, seat, kind, payload=b""):
        seat.tx += 1
        data = struct.pack("<8sIBBB", seat.ident, seat.tx, kind, 255 if kind == 130 else 0, 1) + payload
        self.udp.sendto(data + seat.sign(data), seat.address)

    def dispatch(self, inst, kind, data=b""):
        try:
            self.run_event(inst, kind, data)
        except Trap:
            self.event({1: "connect", 2: "packet", 3: "tick", 4: "leave"}[kind], inst, 500)
            self.drop(inst)

    def run_event(self, inst, kind, data):
        result, payload = self.engine.call(inst.ident, "arc_event", kind, 0, len(data), data=data)
        if result == -2:
            self.drop(inst)
            return
        if result < 0 or (result >> 8) > 32 or (result & 255) > 230:
            raise Trap("SDK invalid WASM output")
        if payload and (result >> 8) <= 1 and inst.seat and inst.seat.address:
            self.send(inst.seat, 130, payload)
        if kind in (2, 3) and kind not in inst.reported:
            self.event("packet" if kind == 2 else "tick", inst, sent=len(data), received=len(payload))
            inst.reported.add(kind)

    def detach(self, inst):
        if self.active is inst:
            self.active = None
        if self.pending is inst:
            self.pending = None
        seat, inst.seat = inst.seat, None
        if seat and seat.address:
            self.event("leave", inst)
            self.dispatch(inst, 4)

    def drop(self, inst):
        if inst.seat and inst.seat.address:
            self.send(inst.seat, 131)
        if self.active is inst:
            self.active = None
        if self.pending is inst:
            self.pending = None
        del self.instances[next(k for k, v in self.instances.items() if v is inst)]
        self.engine.call(inst.ident, "drop")
        self.event("stop", inst)

    def relay(self, data, address):
        if not 31 <= len(data) <= 261:
            return
        for inst in (self.pending, self.active):
            if not inst or inst.seat.ident != data[:8]:
                continue
            seat = inst.seat
            seq, kind = struct.unpack_from("<IB", data, 8)
            if seq <= seat.rx or not hmac.compare_digest(seat.sign(data[:-16]), data[-16:]):
                return
            if seat.address and seat.address != address:
                return
            seat.rx = seq
            if kind == 1:
                if not seat.address:
                    seat.address = address
                    self.dispatch(inst, 1, struct.pack("<Q", self.player))
                if inst.seat and inst in (self.pending, self.active):
                    self.send(seat, 129, struct.pack("<I", 1))
            elif kind == 2 and seat.address and inst is self.active:
                self.dispatch(inst, 2, data[15:-16])
            elif kind == 3 and seat.address and not (self.pending and inst is self.active):
                self.detach(inst)
            return

    def pump(self):
        super().pump()
        now = time.monotonic()
        if self.pending and now > self.deadline:
            self.event("connect", self.pending, 408)
            self.detach(self.pending)
        if now >= self.tick:
            self.tick = now + .1
            for inst in list(self.instances.values()):
                self.dispatch(inst, 3)
