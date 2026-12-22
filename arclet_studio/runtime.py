"""Local managed instances and account RPC for one or two host clients."""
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
from .server_cloud import CALL, POLL, Actor, Mailbox, ServerCloud
from .wasm import Engine, Trap

CALL_VM = 0  # instances count from 1


@dataclass
class Instance:
    ident: int
    code: bytes = field(default_factory=lambda: secrets.token_hex(6).encode())
    seats: dict = field(default_factory=dict)
    incoming: int = 0
    outgoing: int = 0
    reported: set = field(default_factory=set)
    mailbox: Mailbox | None = None
    actor: Actor | None = None
    request: bytes | None = None


@dataclass
class Client:
    active: Instance | None = None
    pending: Instance | None = None
    deadline: float = 0


def response(result=b"", key=b""):
    return struct.pack("<i184s65s256s", 200, result, key, b"127.0.0.1")


class Rejected(Exception):
    pass


class Runtime(LocalTransport):
    def __init__(self, stack, emit, params):
        super().__init__(stack, emit)
        self.engine = Engine(stack, params)
        self.capacity = params["capacity"]
        self.version = params["version"]
        self.instances = {}
        self.clients = {c["player"]: Client() for c in params.get("clients", [params])}
        self.player = next(iter(self.clients))
        self.profiling = params.get("profileRuntime", False)
        self.origin = time.monotonic_ns()
        self.serial = 0
        self.tick = time.monotonic()
        self.cloud = ServerCloud(stack, params)
        self.opened = set()
        self.explained = False
        self.db = sqlite3.connect(params["runtime"])
        stack.callback(self.db.close)
        self.db.executescript("""
            CREATE TABLE IF NOT EXISTS receipts(player INTEGER, nonce BLOB, digest BLOB, value BLOB,
                created INTEGER, PRIMARY KEY(player,nonce));
        """)
        stack.callback(self.close)

    def close(self):
        """The last event of every instance, so that a world saves itself."""
        for inst in list(self.instances.values()):
            self.finish(inst)

    def service_used(self, player):
        self.opened.add(player)

    @property
    def client(self):
        return self.clients[self.player]

    def sample(self, action, inst, **fields):
        if not self.profiling:
            return
        timing = self.engine.metrics or {}
        self.emit("sample", action=action, player=self.player,
                  atMs=(time.monotonic_ns()-self.origin)//1_000_000,
                  instance=inst.ident if inst else 0,
                  players=sum(bool(s.address) for s in inst.seats.values()) if inst else 0,
                  **timing, **fields)

    def event(self, action, instance=None, code=200, **details):
        self.emit("runtime", player=self.player, action=action, code=code, instance=instance.ident if instance else None, **details)

    def rpc(self, nonce, method, data):
        if not re.fullmatch(rb"[A-Za-z0-9_-]{8,12}", nonce) or len(data) > 64:
            raise Rejected(409)
        digest = hashlib.sha256(self.version.encode() + b"/" + method + b"/" + data).digest()
        with self.db:
            self.db.execute("DELETE FROM receipts WHERE created < ?", (int(time.time()) - 3600,))
            previous = self.db.execute("SELECT digest,value FROM receipts WHERE player=? AND nonce=?",
                                       (self.player, nonce)).fetchone()
            if previous:
                if previous[0] != digest:
                    raise Rejected(409)
                return previous[1], True
            if self.player not in self.opened:
                self.opened.add(self.player)
                self.emit("log", source="studio", player=self.player, text="On Arclet Network a game opens Database or "
                          "Files once before it calls the server: a missing object is enough")
            answer = self.invoke(method, data)
            self.db.execute("INSERT INTO receipts VALUES (?,?,?,?,?)",
                            (self.player, nonce, digest, answer, int(time.time())))
            return answer, False

    def invoke(self, method, data):
        """A call in a VM of its own. All its writes are saved together, or none."""
        cost = {}
        self.engine.call(CALL_VM, "start")
        try:
            box, actor = Mailbox(self.engine, CALL_VM), Actor(self.cloud, self.player)
            if box.size is None:
                if not self.explained:
                    self.explained = True
                    self.emit("log", source="studio", player=self.player, text="The server code cannot answer calls: "
                              "it needs SDK 0.2.5 or newer, arclet/cloud_server.h and ARC_SERVER_CALL")
                raise Rejected(409)
            payload, status = struct.pack("<Q28sI", self.player, method, len(data)) + data, CALL
            with self.cloud.transaction() as keep:
                while True:
                    try:
                        request, answer = box.step(payload, status)
                    finally:
                        for key, value in (self.engine.metrics or {}).items():
                            cost[key] = max(cost.get(key, 0), value) if key == "memoryBytes" else cost.get(key, 0) + value
                    if answer is not None:
                        keep()
                        return answer
                    if request is None:
                        raise Rejected(409)  # no reply: the server refused
                    status, payload = actor.answer(request, box.size)
        finally:
            try:
                self.engine.call(CALL_VM, "drop")
            except Trap:
                pass  # the host has stopped, which is reported already
            self.engine.metrics = cost or None

    def ask(self, inst, payload=b"", status=POLL):
        """What the instance wants to read or save. The answer is one more event of its own."""
        if inst.mailbox is None or inst.mailbox.size is None or status == POLL and inst.request is not None:
            return
        metrics = self.engine.metrics
        inst.request, answer = inst.mailbox.step(payload, status)
        self.engine.metrics = metrics
        if answer is not None:
            raise Trap("SDK server answered without a call")

    def serve(self, inst):
        with self.cloud.transaction() as keep:
            status, payload = inst.actor.answer(inst.request, inst.mailbox.size)
            if status == 200:
                keep()
        inst.request = None
        self.ask(inst, payload, status)

    def finish(self, inst):
        """ARC_FINISH and the last save, for at most 3 seconds."""
        try:
            self.engine.call(inst.ident, "arc_event", 5, 0, 0)
            self.ask(inst)
            limit = time.monotonic() + 3
            while inst.request is not None and time.monotonic() < limit:
                self.serve(inst)
        except Trap:
            pass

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
                inst.mailbox, inst.actor = Mailbox(self.engine, inst.ident), Actor(self.cloud)
                self.hook(inst, "arc_instance", len(key), data=key)
                self.hook(inst, "arc_init", self.capacity)
                self.ask(inst)
            except (Rejected, Trap):
                self.engine.call(inst.ident, "drop")
                raise
            self.instances[pair] = inst
            self.event("start", inst)
            self.sample("start", inst)
        return self.instances[pair]

    def exchange(self, player, data):
        self.player = player
        if len(data) == 9 and data[0] == 12:
            self.emit("runtime.client", player=player, clientUs=struct.unpack_from("<Q",data,1)[0])
            return None
        # The simulator confirms the candidate only after receiving a valid UDP welcome.
        if len(data) == 8:
            if self.client.pending and self.client.pending.seats[player].address and struct.unpack("<Q", data)[0] == self.client.pending.ident:
                old, self.client.active, self.client.pending = self.client.active, self.client.pending, None
                if old:
                    self.event("transfer", self.client.active, fromInstance=old.ident)
                    self.detach(old)
                self.event("connect", self.client.active)
            return None
        kind = data[4] if len(data) >= 92 else 0
        action = {12: "rpc", 27: "prepare", 28: "join", 29: "transfer", 7: "leave"}.get(kind, "unsupported")
        target = None
        queued = None
        if kind == 12 and len(data) == 100 + data[5]:
            queued = max(0, time.time_ns()//1000 - struct.unpack_from("<Q", data, len(data)-8)[0])
            data = data[:-8]
        try:
            if kind == 7 and len(data) == 92:
                if not self.client.active or data[8:21].split(b"\0")[0] != self.client.active.code:
                    raise Rejected(404)
                self.detach(self.client.active)
                return response()
            if kind not in (12, 27, 28, 29) or len(data) != 92 + (data[5] if kind == 12 else 65):
                raise Rejected(400)
            code = data[8:21].split(b"\0")[0]
            name = data[21:46].split(b"\0")[0]
            if not re.fullmatch(rb"[A-Za-z0-9_-]{1,24}", name):
                raise Rejected(400)
            if kind == 12:
                self.emit("runtime.begin", action="rpc", player=player)
                self.engine.metrics = None
                try:
                    answer, replay = self.rpc(code, name, data[92:])
                except (Rejected, Trap):
                    self.sample("rpc", self.client.active, method=name.decode(), queueUs=queued,
                                inBytes=len(data)-92, failed=True)
                    raise
                self.sample("rpc", self.client.active, method=name.decode(), queueUs=queued,
                            inBytes=len(data)-92, outBytes=len(answer), replay=replay)
                self.event("rpc", self.client.active, replay=replay, sent=len(data)-92, received=len(answer))
                return response(struct.pack("<I13sBB", 0, b"", len(answer), 0) + answer)
            key = data[92:].split(b"\0")[0]
            text = key.decode()
            if not 1 <= len(key) <= 64 or text != text.strip() or any(unicodedata.category(c) == "Cc" for c in text):
                raise Rejected(400)
            if kind == 29:
                if not self.client.active or self.client.active.code != code:
                    raise Rejected(403)
                dest = name + b"\0" + key
                self.hook(self.client.active, "arc_transfer", player, len(dest), data=dest)
            elif kind == 28 and self.client.active and self.instances.get((name, key)) is not self.client.active:
                raise Rejected(409)
            target = self.prepare(name, key)
            if kind == 27:
                self.event("prepare", target)
                return response(struct.pack("<Q", target.ident))
            if target is not self.client.active:
                used = {s.slot for s in target.seats.values() if s.player != player}
                slot = next((i for i in range(self.capacity) if i not in used), None)
                if slot is None:
                    raise Rejected(409)
                self.hook(target, "arc_accept", player, slot, data=b"\0")
                if self.client.pending:
                    self.detach(self.client.pending)
                self.client.pending = target
                target.seats[player] = Seat(player, slot)
                self.client.deadline = time.monotonic() + 4
            self.event("join", target)
            return response(struct.pack("<Q13s3x", target.ident, target.code), target.seats[player].key.hex().encode())
        except (UnicodeError, Rejected, Trap) as err:
            status = err.args[0] if isinstance(err, Rejected) else 400 if isinstance(err, UnicodeError) else 500
            self.event(action, target or self.client.active, status)
            return struct.pack("<i", status)

    def send(self, inst, seat, kind, payload=b""):
        seat.tx += 1
        mask = sum(1 << s.slot for s in inst.seats.values() if s.address)
        if kind == 129:
            payload = struct.pack("<I", mask)
        data = struct.pack("<8sIBBB", seat.ident, seat.tx, kind, 255 if kind == 130 else seat.slot,
                           mask & 255) + payload
        self.udp.sendto(data + seat.sign(data), seat.address)
        inst.outgoing += len(data) + 16

    def dispatch(self, inst, kind, data=b"", slot=0):
        action = ("", "join", "packet", "tick", "leave")[kind]
        try:
            self.run_event(inst, kind, data, slot)
            if inst in self.instances.values():
                self.ask(inst)
        except Trap:
            self.sample(action, inst, failed=True)
            self.event("connect" if kind == 1 else action, inst, 500)
            self.drop(inst)
            return
        if kind == 3:
            self.sample(action, inst, inBytes=inst.incoming, outBytes=inst.outgoing)
            inst.incoming = inst.outgoing = 0
        else:
            self.sample(action, inst)

    def run_event(self, inst, kind, data, slot):
        result, payload = self.engine.call(inst.ident, "arc_event", kind, slot, len(data), data=data)
        if result == -2:
            self.finish(inst)
            self.drop(inst)
            return
        if result < 0 or (result >> 8) > 32 or (result & 255) > 230:
            raise Trap("SDK invalid WASM output")
        if payload:
            for seat in inst.seats.values():
                if seat.address and (result >> 8) in (0, seat.slot+1):
                    self.send(inst, seat, 130, payload)
        if kind in (2, 3) and kind not in inst.reported:
            self.event("packet" if kind == 2 else "tick", inst, sent=len(data), received=len(payload))
            inst.reported.add(kind)

    def detach(self, inst):
        if self.client.active is inst:
            self.client.active = None
        if self.client.pending is inst:
            self.client.pending = None
        seat = inst.seats.pop(self.player, None)
        if seat and seat.address:
            self.event("leave", inst)
            self.dispatch(inst, 4, slot=seat.slot)

    def drop(self, inst):
        for seat in inst.seats.values():
            if seat.address:
                self.send(inst, seat, 131)
        for client in self.clients.values():
            if client.active is inst:
                client.active = None
            if client.pending is inst:
                client.pending = None
        del self.instances[next(k for k, v in self.instances.items() if v is inst)]
        self.engine.call(inst.ident, "drop")
        self.event("stop", inst)

    def relay(self, data, address):
        if not 31 <= len(data) <= 261:
            return
        for inst in self.instances.values():
            seat = next((s for s in inst.seats.values() if s.ident == data[:8]), None)
            if seat is None:
                continue
            self.player = seat.player
            seq, kind = struct.unpack_from("<IB", data, 8)
            if seq <= seat.rx or not hmac.compare_digest(seat.sign(data[:-16]), data[-16:]):
                return
            if seat.address and seat.address != address:
                return
            inst.incoming += len(data)
            seat.rx = seq
            if kind == 1:
                if not seat.address:
                    seat.address = address
                    self.dispatch(inst, 1, struct.pack("<Q", self.player), seat.slot)
                if inst in (self.client.pending, self.client.active):
                    self.send(inst, seat, 129)
            elif kind == 2 and seat.address and inst is self.client.active:
                self.dispatch(inst, 2, data[15:-16], seat.slot)
            elif kind == 3 and seat.address and not (self.client.pending and inst is self.client.active):
                self.detach(inst)
            return

    def pump(self):
        super().pump()
        now = time.monotonic()
        for player, client in self.clients.items():
            if client.pending and now > client.deadline:
                self.player = player
                self.event("connect", client.pending, 408)
                self.detach(client.pending)
        for inst in list(self.instances.values()):
            if inst.request is not None:
                try:
                    self.serve(inst)
                except Trap:
                    self.event("tick", inst, 500)
                    self.drop(inst)
        if now >= self.tick:
            self.tick = now + .1
            for inst in list(self.instances.values()):
                self.dispatch(inst, 3)
