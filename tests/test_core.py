from unittest import TestCase
from unittest.mock import Mock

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

    def test_refuse_wrong_board(self):
        conn = Mock()
        conn.readline.return_value = b"[studio] ready incorrect\n"
        with self.assertRaisesRegex(ValueError, "Expected"):
            deploy(conn, None, b"data", expected_board="studio-h1")
        conn.write.assert_not_called()

    def test_truncated_game(self):
        with self.assertRaises(ValueError):
            validate_package(b"ACL0")

    def test_native_session_is_the_owner_of_transport(self):
        from contextlib import contextmanager
        from unittest.mock import patch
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
