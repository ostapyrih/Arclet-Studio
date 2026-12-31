from unittest import TestCase
from unittest.mock import Mock, patch

from arclet_studio.run import Session, deploy, test_package as validate_package


class NativeTransportTest(TestCase):
    def test_session(self):
        conn = Mock()
        conn.readline.side_effect = [b"[game] Hello\n", b"[studio] exit 0\n"]
        session = Session(conn, None, b"arc:")
        self.assertEqual(session.poll(), "[game] Hello")
        session.send_input(b"Q")
        conn.write.assert_called_once_with(b"arc:q")
        session.poll()
        self.assertEqual(session.exit_code, 0)
        session.stop()
        self.assertEqual(conn.write.call_count, 1)

    def test_reset_closes_the_game(self):
        conn, log = Mock(), []
        conn.readline.side_effect = [b"[game] rst:0x1 (POWERON_RESET)\n", b"rst:0x1 (POWERON_RESET),boot:0x13 (SPI_FAST_FLASH_BOOT)\r\n"]
        session = Session(conn, None, b"")
        session.on_log = log.append
        session.poll()
        self.assertIsNone(session.exit_code)
        session.poll()
        self.assertEqual((session.exit_code, len(log)), (0, 1))
        session.stop()
        conn.write.assert_not_called()

    def test_restart_by_itself_is_a_failure(self):
        conn = Mock()
        conn.readline.return_value = b"rst:0xf (RTCWDT_BROWN_OUT_RESET),boot:0x13 (SPI_FAST_FLASH_BOOT)\n"
        with self.assertRaisesRegex(ValueError, "BROWN"):
            Session(conn, None, b"").poll()

    def test_refuse_wrong_board(self):
        conn = Mock()
        conn.readline.return_value = b"[studio] ready incorrect\n"
        with self.assertRaisesRegex(ValueError, "Expected"):
            deploy(conn, None, b"data", expected_board="studio-h1")
        conn.write.assert_not_called()

    def test_truncated_game(self):
        with self.assertRaises(ValueError):
            validate_package(b"ACL0")

    def test_native_package(self):
        from pathlib import Path
        from tempfile import TemporaryDirectory
        from arclet_studio import NativeRequest, native_session

        with TemporaryDirectory() as work, patch("arclet_compat.parse", autospec=True) as parse, \
                patch("arclet_studio.run.emulator_binary"), patch("arclet_studio.run.emulator") as emulator, \
                patch("arclet_studio.run.deploy") as upload:
            path = Path(work) / "game.arc"
            path.write_bytes(b"body-signature")
            parsed = parse.return_value
            parsed.manifest = {"kind": "game"}
            parsed.body_end = 4
            emulator.return_value.__enter__.return_value = Mock(), Mock()
            for isolated, payload in ((False, path.read_bytes()), (True, b"body")):
                with native_session(NativeRequest(path, isolated=isolated)) as session:
                    self.assertEqual(session.compatibility, parsed.info.return_value)
                    self.assertEqual(upload.call_args.args[2], payload)
            emulator.reset_mock()
            for kind in ("system", "driver"):
                parsed.manifest = {"kind": kind}
                with self.assertRaisesRegex(ValueError, "ordinary game"):
                    with native_session(NativeRequest(path, isolated=True)):
                        self.fail("unexpected launch")
            emulator.assert_not_called()

    def test_usb_cleanup_on_interrupt(self):
        from pathlib import Path
        from tempfile import TemporaryDirectory
        from arclet_studio import NativeRequest, native_session

        with TemporaryDirectory() as work, patch("arclet_compat.parse", autospec=True), \
                patch("arclet_studio.devconsole.boot"), patch("arclet_studio.run.console") as port:
            path = Path(work) / "game.arc"
            path.write_bytes(b"test")
            conn = port.return_value.__enter__.return_value
            conn.readline.side_effect = [b"[studio] ready studio-h1\n", b"[studio] send 0 4\n",
                                         b"[studio] launch test\n"]
            with self.assertRaises(KeyboardInterrupt):
                with native_session(NativeRequest(path, port="test-port")):
                    raise KeyboardInterrupt
            conn.write.assert_called_with(b"qO")
            port.return_value.__exit__.assert_called_once()

    def test_native_session_is_the_owner_of_transport(self):
        from contextlib import contextmanager
        from arclet_studio import NativeRequest, native_session
        conn = Mock()
        proc = Mock()
        proc.poll.return_value = None
        conn.readline.side_effect = [b"[boot] done\n", b"[studio] ready studio-h1\n",
                                     b"[studio] launch beacon\n", b"[studio] exit 0\n"]
        cleanup = []

        @contextmanager
        def emulator(*args, **kwargs):
            try:
                yield conn, proc
            finally:
                cleanup.append("closed")

        with patch("arclet_studio.run.emulator", emulator), \
                patch("arclet_studio.run.emulator_binary", return_value="qemu"):
            log = []
            with native_session(NativeRequest(installed="beacon", profile="h1"), on_log=log.append) as session:
                session.send_input(b"Q")
                session.poll()
                self.assertEqual(session.exit_code, 0)
            self.assertEqual(cleanup, ["closed"])
            self.assertEqual(conn.write.call_args_list[0].args[0], b"Ibeacon\n")
            self.assertEqual(conn.write.call_args_list[-1].args[0], b"q")
            self.assertEqual(log[0], "[boot] done")


class PairedInputTest(TestCase):
    def test_home_needs_no_player(self):
        from arclet_studio.core import Job
        job = object.__new__(Job)
        job.screens, job.running, job.target, job.proc = {1: "a", 2: "b"}, True, "qemu", Mock()
        job.input(key="Q")
        job.proc.stdin.write.assert_called_once_with(b"Q")
        with self.assertRaisesRegex(ValueError, "Select a player"):
            job.input(buttons=1)

    def test_touch_is_held_until_a_call_without_it(self):
        import sys
        import tempfile
        from pathlib import Path
        from arclet_studio.core import Job
        with tempfile.TemporaryDirectory() as folder:
            job = object.__new__(Job)
            job.screens, job.running, job.target, job.media = {}, True, "host", Path(folder) / "media"
            job.dimensions = dict(width=320, height=240)
            job.media.write_bytes(bytes(8))
            with self.assertRaisesRegex(ValueError, "color console"):
                job.input(buttons=0, touch=[1, 1])
            finger = Path(folder) / "touch"
            finger.write_bytes(bytes(4))
            job.input(buttons=16, touch=[319, 239])
            self.assertEqual(int.from_bytes(finger.read_bytes(), sys.byteorder), 1 << 31 | 319 << 16 | 239)
            self.assertEqual(int.from_bytes(job.media.read_bytes()[4:], sys.byteorder), 16)
            job.input(buttons=16)
            self.assertEqual(finger.read_bytes(), bytes(4))
            for wrong in ([320, 0], [0, -1], [1], [True, 1], "1,1"):
                with self.assertRaisesRegex(ValueError, "Expected touch"):
                    job.input(buttons=0, touch=wrong)
