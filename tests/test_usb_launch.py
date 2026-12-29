"""Replay USB Run at the boundary between the firmware, Core and the window."""
import json
import subprocess
import sys
import unittest
from unittest.mock import Mock, patch

from arclet_studio.run import NoReply, UsbRunError, deploy, usb_lines


class UsbLaunch(unittest.TestCase):
    def link(self, *parts):
        conn = Mock(port=None)
        conn.readline = usb_lines(iter(parts).__next__)
        return conn

    @patch("arclet_studio.run.usb.remember")
    def test_fragmented_handshake_block_and_launch(self, remember):
        conn = self.link(b"[studio] ready bread", b"", b"board-mono\r\n",
                         b"[studio] send 0 5", b"", b"12\n", b"[studio] send 512 1\n",
                         b"[studio] lau", b"nch game\r\n")
        data = bytes(range(256)) * 2 + b"!"
        self.assertEqual(deploy(conn, None, data), b"")
        self.assertEqual([call.args[0] for call in conn.write.call_args_list],
                         [b"T513\n", data[:512], b"!"])
        remember.assert_called_once_with(None, "breadboard-mono")

    @patch("arclet_studio.run.usb.remember")
    def test_refusals(self, _):
        for reply, reason in [(b"error: games volume full", "Storage"),
                              (b"send 0 secret", "0 of 3"),
                              (b"send 0 4", "block length"),
                              (b"rejected: needs an interface this system does not have", "Update Arclet OS"),
                              (b"rejected: needs an interface this system does not have secret", "did not confirm"),
                              (b"rejected: signature does not match (damaged or modified)", "damaged")]:
            with self.subTest(reply=reply):
                chunks = [b"[studio] send 0 3\n"] if reply.startswith(b"rejected") else []
                conn = self.link(*chunks, b"[studio] " + reply + b"\n")
                with self.assertRaisesRegex(UsbRunError, reason) as caught:
                    deploy(conn, None, b"abc", ready=b"ready breadboard-mono")
                self.assertNotIn("secret", str(caught.exception))

    @patch("arclet_studio.run.usb.remember")
    def test_timeout_counts_only_bytes_written(self, _):
        with patch("arclet_studio.run.studio_reply", side_effect=[b"send 0 2", NoReply()]):
            with self.assertRaisesRegex(UsbRunError, "2 of 3"):
                deploy(Mock(), None, b"abc", ready=b"ready breadboard-mono")

    def test_desktop_worker(self):
        for error, expected in [('usb_refusal(b"error: games volume full", 0, 3)', "Storage"),
                                ('ValueError("private serial line")', "USB run failed")]:
            code = ("from arclet_studio import worker\nfrom arclet_studio.run import usb_refusal\n"
                    f"def perform(params, emit): raise {error}\nworker.perform = perform; worker.main()")
            out = subprocess.check_output([sys.executable, "-c", code], text=True, timeout=30,
                                          input=json.dumps(dict(method="session.start", target="usb")) + "\n")
            self.assertNotIn("private", out)
            self.assertIn(expected, json.loads(out)["reason"])
