from contextlib import ExitStack
from pathlib import Path
import struct
import tempfile
import unittest
from unittest.mock import patch

from arclet_studio.core import Core
from arclet_studio.runtime import Runtime, Rejected
from arclet_studio.wasm import Trap


class RuntimeTest(unittest.TestCase):
    def setUp(self):
        stack = ExitStack()
        self.addCleanup(stack.close)
        self.vm = stack.enter_context(patch("arclet_studio.runtime.Engine")).return_value
        self.vm.call.side_effect = lambda ident, name, *args, **data: self.answers(name, *args)
        self.events = []
        self.params = dict(runtime=str(Path(stack.enter_context(tempfile.TemporaryDirectory())) / "rpc"),
                           player=1, capacity=4, version="1.0.0")
        self.runtime = Runtime(stack, lambda name, **event: self.events.append(event), self.params)

    def answers(self, name, *args):
        """A module without Database and Files. The server smoke test runs a real one."""
        return (None, b"") if name == "cloud.open" else (1, b"")

    def test_receipt_conflict(self):
        calls = []

        def module(ident, name, *args, data=b""):
            if name == "cloud.open":
                return 1024, b""
            if name != "arc_cloud_rpc":
                return 1, b""
            calls.append(data)
            self.assertEqual((ident, args), (0, (41, 0)))
            self.assertEqual(struct.unpack("<Q28sI", data[:40]), (self.runtime.player, b"score".ljust(28, b"\0"), 1))
            return -2, bytes([len(calls)])

        self.vm.call.side_effect = module
        rpc = self.runtime.rpc
        self.assertEqual(rpc(b"attempt1", b"score", b"\x01"), (b"\x01", False))
        self.assertEqual(rpc(b"attempt1", b"score", b"\x01"), (b"\x01", True))
        with self.assertRaises(Rejected):
            rpc(b"attempt1", b"score", b"\x02")
        self.runtime.player = 2
        self.assertEqual(rpc(b"attempt1", b"score", b"\x01"), (b"\x02", False))
        self.assertEqual(len(calls), 2)

    def test_no_server_calls_in_the_module(self):
        with self.assertRaises(Rejected):
            self.runtime.rpc(b"attempt1", b"score", b"")

    def test_trap_drops_only_faulted_world(self):
        first = self.runtime.prepare(b"zone", b"a")
        second = self.runtime.prepare(b"zone", b"b")

        def faulted(ident, name, *args, data=b""):
            if ident == first.ident and name == "arc_event":
                raise Trap()
            return 1, b""

        self.vm.call.side_effect = faulted
        self.runtime.dispatch(first, 3)
        self.assertEqual(list(self.runtime.instances.values()), [second])
        self.assertEqual(self.events[-2]["code"], 500)
        self.assertEqual(self.events[-1]["action"], "stop")

    def test_missing_transfer_hook_keeps_source(self):
        source = self.runtime.prepare(b"zone", b"a")
        self.runtime.client.active = source
        self.vm.call.side_effect = None
        self.vm.call.return_value = None, b""
        frame = struct.pack("<4xB3x13s25s46x65s", 29, source.code, b"zone", b"b")
        self.assertEqual(self.runtime.exchange(1, frame), struct.pack("<i", 403))
        self.assertIs(self.runtime.client.active, source)
        self.assertEqual(len(self.runtime.instances), 1)

    def test_no_development_fallback(self):
        core = Core(lambda _: None)
        self.addCleanup(core.close)
        core.environment_set("Development")
        with self.assertRaisesRegex(ValueError, "Local"):
            core.launch(service="runtime")


class RuntimeCompletionTest(unittest.TestCase):
    def test_delayed_peer_keeps_pumping_and_reports_failure(self):
        from unittest.mock import Mock
        from arclet_studio.worker import _host_status
        for result in (0, 7):
            first, delayed = Mock(), Mock()
            first.poll.return_value = 0
            delayed.poll.side_effect = [None, None, result]
            self.assertEqual(list(_host_status([first, delayed], True)), [None, None, result])

    def test_runtime_grace_is_bounded_and_excludes_queue(self):
        from unittest.mock import Mock
        from arclet_studio.worker import _host_status
        first, delayed = Mock(), Mock()
        first.poll.return_value = 0
        delayed.poll.return_value = None
        self.assertEqual(list(_host_status([first, delayed], False)), [0])
        with patch("arclet_studio.worker.time.monotonic", side_effect=[0, 0, 3]):
            self.assertEqual(list(_host_status([first, delayed], True)), [None, 0])
