from contextlib import ExitStack
import json
import struct
import unittest

from arclet_studio.core import Core
from arclet_studio.matchmaking import Queue


class MatchmakingTest(unittest.TestCase):
    def setUp(self):
        stack = ExitStack()
        self.addCleanup(stack.close)
        self.events = []
        self.queue = Queue(stack, lambda event, **data: self.events.append(data))

    def request(self, player, action, ticket=b""):
        data = struct.pack("<4xB87x65s", action, ticket)
        reply = self.queue.exchange(player, data)
        code, state, room, ticket, key = struct.unpack_from("<iB13s65s105x65s", reply)
        self.assertEqual(code, 200)
        return state, room.rstrip(b"\0"), ticket.rstrip(b"\0"), key.rstrip(b"\0")

    def test_assignment_wins_over_cancel(self):
        _, _, ticket, _ = self.request(1, 24)
        self.assertEqual(self.request(1, 24)[2], ticket)
        _, room, other, key = self.request(2, 24)
        self.assertEqual(self.request(1, 26, ticket), (2, room, ticket, b""))
        state, code, _, admission = self.request(1, 25, ticket)
        self.assertEqual((state, code), (2, room))
        self.assertEqual(len(admission), 64)
        self.assertNotEqual(key, admission)
        self.assertEqual(self.request(2, 25, ticket)[0], 5)
        self.assertEqual(sum(r["action"] == "create" for r in self.events), 1)
        self.queue.leave(1)
        self.assertEqual(self.request(2, 25, other)[0], 6)
        for secret in (ticket, other, room, key, admission):
            self.assertNotIn(secret.decode(), json.dumps(self.events))

    def test_reply_to_exited_game(self):
        with ExitStack() as stack:
            child, _ = self.queue.attach(stack, 1)
            child.send(bytes(92))
            child.close()
            self.queue.pump()
            self.queue.pump()

    def test_cancel_invalidates_ticket(self):
        ticket = self.request(1, 24)[2]
        self.assertEqual(self.request(1, 26, ticket), (3, b"", b"", b""))
        self.assertEqual(self.request(1, 25, ticket)[0], 5)
        self.assertEqual(self.request(2, 24)[0], 1)
        self.assertNotEqual(self.request(1, 24)[2], ticket)

    def test_reject_invalid_clients_and_development(self):
        core = Core(lambda message: None)
        self.addCleanup(core.close)
        core.players = [1, 2]
        for players in ([1, 1], [1, True], [1], [1, 3], [1, 2, 3]):
            with self.assertRaisesRegex(ValueError, "distinct"):
                core.launch(players=players)
        core.environment_set("Development")
        with self.assertRaisesRegex(ValueError, "Local"):
            core.launch(players=[1, 2])
