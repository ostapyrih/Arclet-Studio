import socket
import time
import unittest

from arclet_studio import air


def port():
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as s:
        s.bind(("127.0.0.1", 0))
        return s.getsockname()[1]


class AirTest(unittest.TestCase):
    def console(self):
        link = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        self.addCleanup(link.close)
        link.bind(("127.0.0.1", 0))
        link.settimeout(3)
        return link

    def heard(self, sender, receiver, data, to):
        """The next Studio may need a moment to take over."""
        deadline = time.monotonic() + 5
        receiver.settimeout(.3)
        while time.monotonic() < deadline:
            receiver.sendto(b"\0", to)
            time.sleep(.05)
            sender.sendto(data, to)
            try:
                return receiver.recv(256)
            except OSError:
                pass

    def silent(self, receiver):
        receiver.settimeout(.3)
        deadline = time.monotonic() + 5
        while time.monotonic() < deadline:
            try:
                self.fail(f"heard {receiver.recv(256)}")
            except TimeoutError:
                return
            except ConnectionResetError:
                pass  # Windows: an earlier packet met no Studio
        self.fail("no silence")

    def test_packets_reach_the_others_and_survive_the_first_studio(self):
        to = ("127.0.0.1", port())
        a, b = self.console(), self.console()
        first = air.carry(to[1])
        first.__enter__()
        with air.carry(to[1]):
            try:
                self.assertEqual(self.heard(a, b, b"x" * 20, to), b"x" * 20)
                self.silent(a)  # nobody hears himself
            finally:
                first.__exit__(None, None, None)
            self.assertEqual(self.heard(b, a, b"y" * 250, to), b"y" * 250)
            a.sendto(b"z" * 251, to)
            self.silent(b)  # longer than ESP-NOW carries


if __name__ == "__main__":
    unittest.main()
