"""Portable host boundary checks. No QEMU installation or physical board required."""
from pathlib import Path
import subprocess
import sys
import tempfile
from unittest import TestCase

from arclet_studio import platform_io as io
from arclet_studio.run import QemuConsole, connection, listener
from arclet_studio.platform_io import snapshots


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

    def test_uart_keeps_every_byte_and_partial_lines(self):
        script = ("import socket, sys; link = socket.create_connection(('127.0.0.1', int(sys.argv[1]))); "
                  "link.sendall(b'abc'); data = link.recv(16, socket.MSG_WAITALL); link.sendall(data.hex().encode() + b'\\n')")
        sent = bytes(range(16))  # with a carriage return
        with listener(.2) as server, subprocess.Popen([sys.executable, "-c", script, str(server.getsockname()[1])]) as proc:
            with connection(server, proc) as link:
                uart = QemuConsole(link)
                self.assertEqual(uart.readline(), b"")
                uart.write(sent)
                proc.wait(timeout=10)
                self.assertEqual(uart.readline(), b"abc" + sent.hex().encode() + b"\n")
                with self.assertRaisesRegex(ValueError, "UART"):
                    uart.readline()

    def test_emulator_that_does_not_start(self):
        with listener(.2) as server, subprocess.Popen([sys.executable, "-c", ""]) as proc:
            with self.assertRaisesRegex(ValueError, "exited"):
                connection(server, proc)

    def test_snapshots_come_from_another_program(self):
        script = "import sys\nfor name in sys.stdin:\n with open(name.strip(), 'wb') as f: f.write(bytes(range(256)) * 600)\n print(flush=True)"
        with tempfile.TemporaryDirectory() as work, snapshots(work) as take, subprocess.Popen(
                [sys.executable, "-c", script], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True) as proc:
            def write(name):
                proc.stdin.write(name + "\n")
                proc.stdin.flush()
                proc.stdout.readline()

            for _ in range(20):
                self.assertEqual(take(write, 153600), bytes(range(256)) * 600)
            proc.stdin.close()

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
