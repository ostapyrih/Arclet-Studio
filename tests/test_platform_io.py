"""Portable host boundary checks. No QEMU installation or physical board required."""
from pathlib import Path
import subprocess
import sys
import tempfile
from unittest import TestCase

from arclet_studio import platform_io as io
from arclet_studio.run import QemuConsole


class PlatformIO(TestCase):
    def test_exclusive_flash_lease(self):
        with tempfile.TemporaryDirectory() as work:
            path = Path(work) / "flash.lock"
            with path.open("a") as first, path.open("a") as other:
                io.lock_flash(first)
                with self.assertRaises(BlockingIOError):
                    io.lock_flash(other)
            with path.open("a") as again:
                io.lock_flash(again)

    def test_partial_uart_line_and_eof(self):
        script = ("import sys; out=sys.stdout.buffer; out.write(b'abc'); out.flush(); "
                  "sys.stdin.buffer.read(1); out.write(b'def\\n'); out.flush()")
        with subprocess.Popen([sys.executable, "-c", script], stdin=subprocess.PIPE,
                              stdout=subprocess.PIPE, bufsize=0) as proc:
            try:
                uart = QemuConsole(proc)
                self.assertEqual(uart.readline(), b"")
                uart.write(b"x")
                proc.wait(timeout=10)
                self.assertEqual(uart.readline(), b"abcdef\n")
                with self.assertRaisesRegex(ValueError, "UART"):
                    uart.readline()
            finally:
                if proc.poll() is None:
                    proc.kill()

    def test_child_session_datagram(self):
        script = ("import socket, sys; sock=socket.socket(fileno=int(sys.argv[1])); "
                  "sock.settimeout(4); sock.send(b'ready'); assert sock.recv(32)==b'ok'")
        with io.session_pair() as (parent, child, opts):
            parent.settimeout(5)
            with subprocess.Popen([sys.executable, "-c", script, str(child.fileno())], **opts) as proc:
                child.close()
                self.assertEqual(parent.recv(32), b"ready")
                parent.send(b"ok")
                self.assertEqual(proc.wait(timeout=5), 0)

    def test_optional_usb(self):
        try:
            import serial
        except ImportError:
            self.skipTest("requires USB extra")
        with serial.serial_for_url("loop://", timeout=1) as uart:
            uart.write(b"arclet\n")
            self.assertEqual(uart.readline(), b"arclet\n")
        self.assertFalse(uart.is_open)
