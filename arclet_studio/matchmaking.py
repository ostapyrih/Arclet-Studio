"""One private two-seat relay queue per Local host operation."""
from contextlib import suppress
from dataclasses import dataclass, field
import hashlib
import hmac
import os
import secrets
import socket
import struct

from .platform_io import session_pair


@dataclass
class Seat:
    player: int
    slot: int
    ticket: bytes = field(default_factory=lambda: secrets.token_hex(32).encode())
    key: bytes = field(default_factory=lambda: secrets.token_bytes(32))
    address: tuple | None = None
    rx: int = 0
    tx: int = 0
    sent: bool = False

    @property
    def ident(self):
        return hashlib.sha512(self.key).digest()[:8]

    def sign(self, data):
        return hmac.digest(self.key, data, "sha512")[:16]


class LocalTransport:
    def __init__(self, stack, emit):
        self.emit = emit
        self.links = {}
        self.udp = stack.enter_context(socket.socket(socket.AF_INET, socket.SOCK_DGRAM))
        self.udp.bind(("127.0.0.1", 0))
        self.udp.setblocking(False)

    def attach(self, stack, player):
        parent, child, options = stack.enter_context(session_pair())
        parent.setblocking(False)
        self.links[player] = parent
        env = dict(os.environ, ARCLET_SESSION_FD=str(child.fileno()),
                   ARCLET_LOCAL_RELAY_PORT=str(self.udp.getsockname()[1]))
        return child, dict(options, env=env)

    def pump(self):
        for player, link in self.links.items():
            # A game may exit between its last request and our reply.
            try:
                data = link.recv(256)
            except (BlockingIOError, ConnectionError):
                continue
            reply = self.exchange(player, data)
            if reply is not None:
                with suppress(ConnectionError):
                    link.send(reply)
        for _ in range(32):
            try:
                data, address = self.udp.recvfrom(65535)
            except (BlockingIOError, ConnectionResetError):
                break
            self.relay(data, address)


class Queue(LocalTransport):
    def __init__(self, stack, emit):
        super().__init__(stack, emit)
        self.seats = {}
        self.ended = {}
        self.room = b""

    def event(self, player, action, code=200, state=None):
        self.emit("matchmaking", player=player, action=action, code=code, state=state)

    def exchange(self, player, data):
        action = data[4] if len(data) >= 92 else 0
        name = {24: "join", 25: "poll", 26: "cancel", 7: "leave"}.get(action)

        def fail(code):
            self.event(player, name or "unsupported", code)
            return struct.pack("<i", code)

        if not name or len(data) != (92 if action == 7 else 157):
            return fail(400)
        seat = self.seats.get(player)
        if action == 7:
            if not seat or not self.room or data[8:21].split(b"\0")[0] != self.room:
                return fail(404)
            self.leave(player)
            return struct.pack("<i184s65s256s", 200, b"", b"", b"")
        if action == 24:
            self.ended.pop(player, None)
            if not seat:
                seat = self.seats[player] = Seat(player, len(self.seats))
        elif not seat or data[92:] != seat.ticket + b"\0":
            ended = self.ended.get(player) == data[92:]
            if ended:
                del self.ended[player]
            self.event(player, name, state="ended" if ended else "expired")
            return struct.pack("<i184s65s256s", 200, bytes([6 if ended else 5]), b"", b"")
        assigned = len(self.seats) == 2
        # A late cancellation must never tear down an assigned room.
        if action == 26 and not assigned:
            del self.seats[player]
            self.event(player, name, state="cancelled")
            return struct.pack("<i184s65s256s", 200, bytes([3]), b"", b"")
        self.event(player, name, state="assigned" if assigned else "waiting")
        if assigned and not self.room:
            self.room = secrets.token_hex(6).encode()
            for peer in self.seats:
                self.event(peer, "matched")
            self.event(player, "create")
        result = struct.pack("<B13s65s", 2 if assigned else 1, self.room, seat.ticket)
        return struct.pack("<i184s65s256s", 200, result,
                           seat.key.hex().encode() if assigned and action != 26 else b"", b"127.0.0.1")

    def send(self, seat, kind, slot, payload=b""):
        seat.tx += 1
        mask = sum(1 << s.slot for s in self.seats.values() if s.address)
        data = struct.pack("<8sIBBB", seat.ident, seat.tx, kind, slot, mask) + payload
        self.udp.sendto(data + seat.sign(data), seat.address)

    def leave(self, player):
        self.event(player, "leave")
        for peer, seat in self.seats.items():
            self.ended[peer] = seat.ticket + b"\0"
            if peer != player:
                if seat.address:
                    self.send(seat, 131, seat.slot)
                self.event(peer, "disconnect")
        self.seats.clear()
        self.room = b""

    def relay(self, data, address):
        if not self.room or not 31 <= len(data) <= 261:
            return
        seat = next((s for s in self.seats.values() if s.ident == data[:8]), None)
        if not seat or not hmac.compare_digest(seat.sign(data[:-16]), data[-16:]):
            return
        seq, kind = struct.unpack_from("<IB", data, 8)
        if seq <= seat.rx or (seat.address and seat.address != address):
            return
        seat.rx = seq
        if kind == 1:
            fresh = not seat.address
            seat.address = address
            if fresh:
                self.event(seat.player, "connect")
            for peer in self.seats.values():
                if peer.address and (fresh or peer is seat):
                    self.send(peer, 129, peer.slot)
        elif kind == 2 and seat.address and len(data) > 31:
            for peer in self.seats.values():
                if peer.address and peer is not seat:
                    self.send(peer, 130, seat.slot, data[15:-16])
                    if not seat.sent:
                        seat.sent = True
                        self.event(seat.player, "relay")
        elif kind == 3 and seat.address:
            self.leave(seat.player)
