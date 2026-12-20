"""Private per-session mailbox between a host game and the Local worker."""
from contextlib import contextmanager, closing, ExitStack
import mmap
from pathlib import Path
import struct

from .database import configuration, Database, LIMIT, FILE_LIMIT

BODY = 128
HEADER = struct.Struct("<IQH")


def pump(slot, database, player, emit):
    if slot[0] != 1:
        return
    action = {1: "get", 2: "put", 3: "delete"}.get(slot[2])
    service = "storage" if slot[3] else "database"
    if isinstance(database, dict):
        database = database.get(service)
    schema, revision, size = HEADER.unpack_from(slot, 4)
    extended = service == "storage" and slot[124]
    if extended:
        size = struct.unpack_from("<I", slot, 120)[0]
    capacity = FILE_LIMIT if extended else LIMIT
    if database is None or slot[3] not in (0, 1) or database.storage != bool(slot[3]):
        result = -100, 0, 0, b""
    elif action is None or size > capacity or size > len(slot) - BODY:
        result = -98, 0, 0, b""
    else:
        emit(service + ".begin", action=action)
        if slot[1]:
            result = -95, 0, 0, b""
        else:
            name, key = (slot[i:i+49].split(b"\0", 1)[0].decode("ascii", "replace") for i in (18, 67))
            if database.storage:
                with memoryview(slot)[BODY:BODY+capacity] as buf:
                    result = database.request(player, action, name, key, schema, revision, buf[:size], sink=buf)
            else:
                result = database.request(player, action, name, key, schema, revision, slot[BODY:BODY+size])
        emit(service + ".end", code=result[0], sent=size, received=len(result[3]))
    code, schema, revision, body = result
    HEADER.pack_into(slot, 4, schema, revision, len(body) & 65535)
    struct.pack_into("<I", slot, 120, len(body))
    struct.pack_into("<i", slot, 116, code)
    if not isinstance(body, memoryview):
        slot[BODY:BODY+len(body)] = body
    slot[0] = 2


@contextmanager
def bridge(params, args, emit):
    services = [name for name in ("database", "storage") if name in params]
    if not services:
        yield None
        return
    path = Path(params["media"]).with_name("cloud")
    with ExitStack() as stack:
        stores = {}
        for service in services:
            args.extend(["--studio-" + service, str(path)])
            stores[service] = Database(params[service], configuration(Path(params["root"]), service),
                                       storage=service == "storage")
            stack.enter_context(closing(stores[service].db))
        with path.open("x+b") as file:
            size = BODY + (FILE_LIMIT if "storage" in stores else LIMIT)
            file.truncate(size)
            with mmap.mmap(file.fileno(), size) as slot:
                yield lambda: pump(slot, stores, params["player"], emit)
