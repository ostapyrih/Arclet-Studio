"""Local Database and Files for the game's own server code, as Arclet Network serves them.

The module and its host exchange binary messages in a mailbox of the module's memory. The
layouts are those of the SDK's arclet/cloud_server.h. Rules guard players only: the server
reads and writes every object of the game."""
from contextlib import closing, contextmanager
from pathlib import Path
import re
import struct

from .database import Database, FILE_LIMIT, LABEL, LIMIT, canonical, configuration, decode, require
from .wasm import Trap

CALL, POLL = 0, 1  # what is not a reply status
REQUEST = struct.Struct("<BBBBiqqII52s52s52s4x")
REPLY = struct.Struct("<qiIII")
ITEM = struct.Struct("<qqI52s")
READ_PART = 48 << 10
PAGE = 100
PLAYERS = (1, 2)


class Refused(Exception):
    """A status for the module, which decides itself what to do."""


def text(raw):
    value, end, rest = raw.partition(b"\0")
    if not end or rest.strip(b"\0"):
        raise Trap("SDK invalid server request")
    return value.decode("ascii", "replace")


def compact(doc):
    return re.sub(r'("(?:[^"\\]|\\.)*")|\s', r"\1", doc)


class ServerCloud:
    def __init__(self, stack, params):
        self.stores = {}
        for kind, service in ((1, "database"), (2, "storage")):
            if service in params:
                store = Database(params[service], configuration(Path(params["root"]), service), storage=kind == 2)
                stack.enter_context(closing(store.db))
                self.stores[kind] = store

    @contextmanager
    def transaction(self):
        """Yields a function that keeps the changes; without it nothing is saved."""
        kept = []
        for store in self.stores.values():
            store.db.execute("BEGIN IMMEDIATE")
        try:
            yield lambda: kept.append(True)
        finally:
            for store in self.stores.values():
                store.db.commit() if kept else store.db.rollback()


class Actor:
    """One call, or one match. Parts of a file may come in several requests."""
    def __init__(self, cloud, player=0):
        self.cloud, self.player = cloud, player
        self.pending, self.parts = None, b""

    def answer(self, request, capacity):
        """(status, reply) for one request inside a transaction."""
        fields = REQUEST.unpack_from(request)
        body = request[REQUEST.size:]
        op, kind, flags, zero, schema, owner, revision, offset, size = fields[:9]
        name, key, after = map(text, fields[9:])
        if op not in (1, 2, 3, 4) or kind not in (1, 2) or flags > 7 or zero or (op != 2 and body):
            raise Trap("SDK invalid server request")
        files, more, everyone = kind == 2, bool(flags & 2), bool(flags & 4)
        revision = revision if flags & 1 else None
        listing, reading = op == 4, op == 1
        try:
            if (not LABEL.fullmatch(name) or owner < 0 or schema < 0 or (revision or 0) < 0 or listing != (not key)
                    or key and (not LABEL.fullmatch(key) or after or everyone) or more and op != 2
                    or offset and not (files and reading) or size and not (files and reading or listing)):
                raise Refused(400)
            store = self.cloud.stores.get(kind)
            if store is None:
                raise Refused(403)
            policy = store.policies.get(name)
            if policy is None:
                raise Refused(404)
            chosen, owner = owner, owner or self.player
            if policy.shared:
                owner = 0
            elif not owner and not everyone:
                raise Refused(400)
            if listing:
                if schema or revision is not None or after and not LABEL.fullmatch(after) or not 1 <= size <= PAGE \
                        or everyone and policy.shared:
                    raise Refused(400)
                reply = self.list(store, name, chosen if everyone else owner, after, everyone, size)
            elif reading:
                if schema or not files and revision is not None or files and not 1 <= size <= READ_PART:
                    raise Refused(400)
                reply = self.get(store, name, owner, key, revision, offset, size)
            else:
                reply = self.write(store, policy, (name, owner, key), op == 3, schema or 1, revision, more, body, chosen)
        except Refused as status:
            return status.args[0], b""
        return (200, reply) if len(reply) <= capacity else (413, b"")

    @staticmethod
    def get(store, name, owner, key, revision, offset, size):
        row = store.db.execute("SELECT schema,revision,body FROM docs WHERE name=? AND owner=? AND key=?",
                               (name, owner, key)).fetchone()
        if not row:
            raise Refused(404)
        schema, current, body = row
        if not store.storage:
            body = compact(bytes(body).decode()).encode()
            return REPLY.pack(current, schema, len(body), 0, 0) + body
        if revision is not None and revision != current:
            raise Refused(409)
        end = min(offset + size, body)
        chunks = store.db.execute("SELECT data FROM chunks WHERE revision=? AND part BETWEEN ? AND ? ORDER BY part",
                                  (current, offset // 4096 * 4096, end - 1)) if offset < end else ()
        data = b"".join(row[0] for row in chunks)[offset % 4096:][:max(0, end - offset)]
        return REPLY.pack(current, schema, body, 0, 0) + data

    @staticmethod
    def list(store, name, owner, after, everyone, size):
        where = "(owner,key)>(?,?)" if everyone else "owner=? AND key>?"
        length = "body" if store.storage else "length(body)"
        rows = store.db.execute(f"SELECT owner,revision,{length},key FROM docs WHERE name=? AND {where}"
                                " ORDER BY owner,key LIMIT ?", (name, owner, after, size + 1)).fetchall()
        items = b"".join(ITEM.pack(*row[:3], row[3].encode()) for row in rows[:size])
        return REPLY.pack(0, 0, 0, min(size, len(rows)), len(rows) > size) + items

    def write(self, store, policy, args, delete, schema, revision, more, body, chosen):
        if not store.storage and more or bool(body) == delete:
            raise Refused(400)
        if store.storage and not delete:
            if self.pending != args:
                self.pending, self.parts = args, b""
            self.parts += body
            if len(self.parts) > FILE_LIMIT:
                self.pending = None
                raise Refused(400)
            if more:
                return REPLY.pack(0, 0, len(self.parts), 0, 0)
            body, self.pending, self.parts = self.parts, None, b""
        elif not delete:
            try:
                doc = decode(body)
                require(isinstance(doc, dict))
                body = canonical(doc).encode()
                require(len(body) <= LIMIT)
            except (ValueError, TypeError, RecursionError, ArithmeticError):
                raise Refused(400) from None
        if chosen and chosen not in PLAYERS:
            raise Refused(404)
        where = " WHERE name=? AND owner=? AND key=?"
        row = store.db.execute("SELECT schema,revision,body FROM docs" + where, args).fetchone()
        if revision is None and not row and delete:
            raise Refused(404)
        current = row[1] if row else 0
        if schema != policy.schema or revision not in (None, current) or delete and not row:
            raise Refused(409)
        if not delete and not store.room(args[1], row, len(body)):
            raise Refused(429)
        if row:
            if store.storage:
                store.db.execute("DELETE FROM chunks WHERE revision=?", (current,))
            store.db.execute("DELETE FROM docs" + where, args)
        return REPLY.pack(0 if delete else store.insert(*args, body), 0, 0, 0, 0)


class Mailbox:
    """The module's side: one VM of the engine and what it asks for."""
    def __init__(self, engine, ident):
        self.engine, self.ident = engine, ident
        self.size, _ = engine.call(ident, "cloud.open")
        if self.size is not None and not 1024 <= self.size <= 128 << 10:
            raise Trap("SDK invalid server mailbox")

    def step(self, payload, status):
        """(request, answer): what the module wants next, or its answer to a call."""
        size, data = self.engine.call(self.ident, "arc_cloud_rpc", len(payload), status, data=payload)
        if size == 0:
            return None, None
        if size < 0:
            if not 1 <= len(data) <= 128:
                raise Trap("SDK invalid server answer")
            return None, data
        if not REQUEST.size <= size <= self.size:
            raise Trap("SDK invalid server request")
        return data, None
