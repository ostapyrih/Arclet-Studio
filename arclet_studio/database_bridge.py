"""Private per-session mailbox between a host game and the Local worker."""
from contextlib import contextmanager, closing
import mmap
from pathlib import Path
import struct

from .database import configuration, Database, LIMIT

BODY = 128
HEADER = struct.Struct("<IQH")


def pump(slot, database, player, emit):
    if slot[0] != 1:
        return
    action = {1: "get", 2: "put", 3: "delete"}.get(slot[2])
    schema, revision, size = HEADER.unpack_from(slot, 4)
    if action is None or size > LIMIT:
        result = -98, 0, 0, b""
    else:
        emit("database.begin", action=action)
        if slot[1]:
            result = -95, 0, 0, b""
        else:
            name, key = (slot[i:i+49].split(b"\0", 1)[0].decode("ascii", "replace") for i in (18, 67))
            result = database.request(player, action, name, key, schema, revision, slot[BODY:BODY+size])
        emit("database.end", code=result[0], sent=size, received=len(result[3]))
    code, schema, revision, body = result
    HEADER.pack_into(slot, 4, schema, revision, len(body))
    struct.pack_into("<i", slot, 116, code)
    slot[BODY:BODY+len(body)] = body
    slot[0] = 2


@contextmanager
def bridge(params, args, emit):
    if "database" not in params:
        yield None
        return
    path = Path(params["media"]).with_name("database")
    args.extend(["--studio-database", str(path)])
    database = Database(params["database"], configuration(Path(params["root"])))
    with closing(database.db), path.open("x+b") as file:
        file.truncate(BODY + LIMIT)
        with mmap.mmap(file.fileno(), BODY + LIMIT) as slot:
            yield lambda: pump(slot, database, params["player"], emit)
