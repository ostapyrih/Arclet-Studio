"""Local services over the console's line: the wire of Arclet's os/kernel/studio_link.h."""
import base64
import json
from pathlib import Path
import sqlite3
import struct
import tempfile
import time
from unittest import TestCase
from unittest.mock import Mock

from arclet_studio import link
from arclet_studio.run import DevelopmentError, deploy


class Console:
    """What the console does with the line: sends pieces, acknowledges every frame."""
    def __init__(self, services, player, prefix=b""):
        self.frames, self.prefix, self.acknowledge = [], prefix, True
        self.line = services.attach(player, self.write, prefix)

    def write(self, data):
        assert data.startswith(self.prefix + b"W")
        data = data[len(self.prefix) + 1:]
        kind, size = data[:1].decode(), struct.unpack_from("<H", data, 1)[0]
        assert size == len(data) - 3 <= 262
        self.frames.append((kind, data[3:]))
        if self.acknowledge:
            self.line("[link] a")

    def send(self, kind, data, seq=0, last="."):
        pieces = [data[i:i + 177] for i in range(0, len(data), 177)]
        for n, piece in enumerate(pieces, 1):
            self.line(f"[link] {kind}{seq}{last if n == len(pieces) else '+'} {base64.b64encode(piece).decode()}")

    def get(self, kind, timeout=3):
        limit = time.monotonic() + timeout
        while time.monotonic() < limit:
            for frame in self.frames:
                if frame[0] == kind:
                    self.frames.remove(frame)
                    return frame[1]
            time.sleep(.002)
        raise AssertionError(f"no {kind} in {self.frames}")

    def database(self, seq, method, name=b"scores", key=b"me", schema=0, revision=0, body=b"", kind="d"):
        self.send(kind, link.REQUEST.pack(revision, schema, len(body) & 0xffff, method, 0, name, key) + body, seq)
        answer = self.get("d")
        assert answer[0] == seq
        status, schema, revision, size = struct.unpack("<iIQI", answer[1:])
        data = b""
        while len(data) < size:
            part = self.get("b")
            assert part[0] == seq
            data += part[1:]
        return status, revision, data


def ask(action, code=b"", ticket=b""):
    return struct.pack("<4sB3x13s71s65s", b"", action, code, b"", ticket)


class LinkTest(TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root, self.events = Path(folder.name), []
        (self.root / "studio").mkdir()
        (self.root / "game.json").write_text(json.dumps(dict(id="game")))

    def open(self, **params):
        services = link.Local(dict(root=str(self.root), player=1, **params), lambda name, **data: self.events.append((name, data)))
        services.__enter__()
        self.addCleanup(services.__exit__)
        return services

    def test_database_and_files(self):
        rules = dict(version=1, read="signedIn", create="signedIn", update="signedIn", delete="signedIn")
        for service, extra in (("database", {}), ("storage", {})):
            (self.root / f"studio/{service}.json").write_text(json.dumps(
                {"collections": {"scores": dict(scope="private", rules=rules, **extra)}}))
        console = Console(self.open(database=str(self.root / "db"), storage=str(self.root / "files")), 1, b"arc:")
        text = json.dumps({"proof": "x" * 1000}).encode()
        status, revision, _ = console.database(1, 2, schema=1, body=text)
        self.assertEqual(status, 204)
        status, again, body = console.database(2, 1)
        self.assertEqual((status, again, json.loads(body)), (200, revision, json.loads(text)))
        self.assertEqual(console.database(3, 2, schema=1, body=text)[0], 409)
        self.assertEqual(console.database(4, 1, name=b"other")[0], 403)
        self.assertEqual(console.database(5, 9)[0], -98)
        blob = bytes(range(256)) * 12
        self.assertEqual(console.database(6, 2, schema=1, body=blob, kind="f")[0], 204)
        self.assertEqual(console.database(7, 1, kind="f")[2], blob)
        self.assertIn(("database.end", dict(code=204, sent=len(text), received=0)), self.events)
        self.assertIn(("storage.end", dict(code=200, sent=0, received=len(blob))), self.events)

    def test_a_dropped_message_leaves_nothing_behind(self):
        console = Console(self.open(), 1)
        console.send("d", bytes(200), 1, last="!")
        self.assertEqual(console.database(2, 1)[0], -100)  # the game has no database
        console.line("[link] d1. not base64 at all")
        self.assertEqual(console.database(3, 1)[0], -100)

    def test_two_consoles_meet(self):
        services = self.open(clients=[dict(player=1), dict(player=2)])
        one, two = (Console(services, n) for n in (1, 2))
        one.send("s", ask(24), 1)
        reply = one.get("s")
        self.assertEqual((reply[0], struct.unpack_from("<iB", reply, 1), len(reply)), (1, (200, 1), 254))
        ticket = reply[5 + 14:5 + 79]
        two.send("s", ask(24), 1)
        self.assertEqual(two.get("s")[5], 2)
        one.send("s", ask(25, ticket=ticket), 2)
        self.assertEqual(one.get("s")[5], 2)
        keys = {seat.player: seat for seat in services.transport.seats.values()}

        def packet(player, seq, kind, payload=b""):
            data = struct.pack("<8sIBBB", keys[player].ident, seq, kind, 0, 0) + payload
            return data + keys[player].sign(data)
        one.send("m", packet(1, 1, 1))
        two.send("m", packet(2, 1, 1))
        self.assertEqual(one.get("m")[12], 129)
        self.assertEqual(two.get("m")[12], 129)
        one.send("m", packet(1, 2, 2, b"hello"))
        while (data := two.get("m"))[12] != 130:
            pass
        self.assertEqual(data[15:-16], b"hello")
        two.acknowledge = False
        two.frames.clear()
        for seq in range(3, 40):
            one.send("m", packet(1, seq, 2, bytes([seq])))
        time.sleep(.2)
        self.assertEqual(len(two.frames), 1)
        two.acknowledge = True
        two.line("[link] a")
        time.sleep(.2)
        self.assertLessEqual(len(two.frames), 9)
        self.assertEqual(two.frames[-1][1][15], 39)  # the newest, not the oldest

    def test_a_failure_reaches_the_run(self):
        with self.assertRaises(sqlite3.Error):
            self.open(database=str(self.root / "missing/db"))

    def test_an_old_console_is_told_apart(self):
        conn = Mock()
        with self.assertRaisesRegex(DevelopmentError, "0.2.26"):
            deploy(conn, None, b"abc", ready=b"ready studio-s3", local=True)
        conn.write.assert_not_called()
        conn.readline.side_effect = [b"[studio] send 0 3", b"[studio] launch 0"]
        deploy(conn, None, b"abc", ready=b"ready studio-s3", said={"[dev] local-v1"}, local=True)
        self.assertTrue(conn.write.call_args_list[0].args[0].startswith(b"K3"))
