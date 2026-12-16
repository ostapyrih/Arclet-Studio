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
