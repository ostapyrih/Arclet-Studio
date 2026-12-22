"""Local services for a game on a console, over the line it already has with Studio: a USB cable
or a virtual console's UART. The other side and the wire are in Arclet's os/kernel/studio_link.h.

One thread answers every console of the run, so matches and server code see their players in order.
"""
import base64
from collections import deque
from contextlib import ExitStack, closing
from pathlib import Path
import queue
import re
import socket
import struct
import threading
import time

from .database import Database, configuration
from .matchmaking import Queue
from .runtime import Runtime

CAPABILITY = "[dev] local-v1"
REQUEST = struct.Struct("<QIHBB49s49s6x")
BODY = 256
LINE = re.compile(r"\[link\] ([sdfcm])(\d)([+.!]) ([A-Za-z0-9+/=]*)")
ACTIONS = {1: "get", 2: "put", 3: "delete"}


class Wire:
    """One console. It takes a frame at a time and says when it has read it."""
    def __init__(self, player, write, prefix, tags):
        self.player, self.write, self.prefix, self.tags = player, write, prefix, tags
        self.parts, self.frames, self.sent = {}, deque(), None
        self.udp = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        self.udp.bind(("127.0.0.1", 0))
        self.udp.setblocking(False)

    def send(self, kind, data):
        # The network drops datagrams a slow console cannot take; the old ones are worth least.
        if kind == b"m" and sum(k == b"m" for k, _ in self.frames) >= 8:
            self.frames.remove(next(f for f in self.frames if f[0] == b"m"))
        self.frames.append((kind, bytes(data)))
        self.next()

    def next(self, read=False):
        if read or self.sent and time.monotonic() - self.sent > 1:
            self.sent = None
        if self.frames and not self.sent:
            kind, data = self.frames.popleft()
            self.write(self.prefix + b"W" + kind + struct.pack("<H", len(data)) + data)
            self.sent = time.monotonic()

    def take(self, line):
        """The kind, number and bytes of a message once its last piece is here."""
        found = LINE.fullmatch(line)
        if not found:
            return None
        kind, seq, mark, text = found.groups()
        part = self.parts.setdefault(kind, bytearray())
        part += base64.b64decode(text)
        if mark == "+":
            return None
        del self.parts[kind]
        return (kind, int(seq), bytes(part)) if mark == "." else None


class Local:
    """`with Local(params, emit) as services`: the same backends as the simulator's Local run."""
    def __init__(self, params, emit):
        self.params, self.emit = params, emit
        self.inbox, self.wires = queue.SimpleQueue(), []
        self.ready, self.ended = threading.Event(), threading.Event()
        self.failure = None
        self.thread = threading.Thread(target=self.run)

    def __enter__(self):
        self.thread.start()
        self.ready.wait()
        if self.failure:
            self.thread.join()
            raise self.failure
        return self

    def __exit__(self, *_):
        self.ended.set()
        self.thread.join()

    def attach(self, player, write, prefix=b""):
        wire = Wire(player, write, prefix, dict(player=player) if "clients" in self.params else {})
        self.inbox.put((wire, None))
        return lambda line: self.inbox.put((wire, line))

    def check(self):
        if self.failure:
            raise self.failure

    def run(self):
        try:
            with ExitStack() as stack:
                self.stores = {}
                for service in ("database", "storage"):
                    if service in self.params:
                        store = Database(self.params[service], configuration(Path(self.params["root"]), service),
                                         storage=service == "storage")
                        stack.enter_context(closing(store.db))
                        self.stores[service] = store
                self.transport = None
                if "runtime" in self.params:
                    self.transport = Runtime(stack, self.emit, self.params)
                elif "clients" in self.params:
                    self.transport = Queue(stack, self.emit)
                stack.callback(lambda: [wire.udp.close() for wire in self.wires])
                self.ready.set()
                while not self.ended.is_set():
                    self.step()
        except BaseException as exc:
            self.failure = exc
        finally:
            self.ready.set()

    def step(self):
        try:
            wire, line = self.inbox.get(timeout=.005)
            while True:
                if line is None:
                    self.wires.append(wire)
                elif line == "[link] a":
                    wire.next(read=True)
                elif message := wire.take(line):
                    self.answer(wire, *message)
                wire, line = self.inbox.get_nowait()
        except queue.Empty:
            pass
        if self.transport:
            self.transport.pump()
        for wire in self.wires:
            try:
                while True:
                    wire.send(b"m", wire.udp.recv(261))
            except (BlockingIOError, ConnectionResetError):
                pass
            wire.next()

    def answer(self, wire, kind, seq, data):
        if kind in "df":
            self.data(wire, "storage" if kind == "f" else "database", seq, data)
        elif kind == "s":
            reply = self.transport.exchange(wire.player, data) if self.transport else struct.pack("<i", -1)
            if reply is not None:
                wire.send(b"s", bytes([seq]) + reply[:253])  # without the relay's address: datagrams come here too
        elif self.transport and kind == "c":
            self.transport.exchange(wire.player, data)
        elif self.transport:
            wire.udp.sendto(data, self.transport.udp.getsockname())

    def data(self, wire, service, seq, message):
        if len(message) < REQUEST.size:
            return
        revision, schema, _, method, _, name, key = REQUEST.unpack_from(message)
        action, body, store = ACTIONS.get(method), message[REQUEST.size:], self.stores.get(service)
        if store is None:
            result = -100, 0, 0, b""
        elif action is None:
            result = -98, 0, 0, b""
        else:
            self.emit(service + ".begin", action=action, **wire.tags)
            name, key = (text.split(b"\0", 1)[0].decode("ascii", "replace") for text in (name, key))
            result = store.request(wire.player, action, name, key, schema, revision, body)
            self.emit(service + ".end", code=result[0], sent=len(body), received=len(result[3]), **wire.tags)
            if isinstance(self.transport, Runtime):
                self.transport.service_used(wire.player)
        status, schema, revision, body = result
        head = bytes([seq])
        wire.send(b"d", head + struct.pack("<iIQI", status, schema, revision, len(body)))
        for at in range(0, len(body), BODY):
            wire.send(b"b", head + body[at:at + BODY])
