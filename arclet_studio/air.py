"""ESP-NOW between virtual consoles. An emulator has no radio: its system sends each packet
to this computer over UDP, and here it goes to every other console that said hello lately."""
from contextlib import contextmanager
import socket
import threading
import time

PORT = 47147  # os/port/esp32/net.cpp
SILENT = 5  # seconds; a console says hello every second


def relay(link, ended, clock=time.monotonic):
    heard = {}
    while not ended.is_set():
        try:
            data, sender = link.recvfrom(256)
        except TimeoutError:
            continue
        except OSError:
            continue  # Windows reports here that a console has gone
        now = clock()
        heard[sender] = now
        if not 20 <= len(data) <= 250:  # a hello; ESP-NOW carries no more
            continue
        for other, last in list(heard.items()):
            if now - last > SILENT:
                del heard[other]
            elif other != sender:
                try:
                    link.sendto(data, other)
                except OSError:
                    pass


def serve(ended, port=PORT):
    """The first Studio on this computer carries the packets of all; the next takes over when it closes."""
    while not ended.is_set():
        with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as link:
            link.settimeout(.3)
            try:
                link.bind(("127.0.0.1", port))
            except OSError:
                ended.wait(.5)
                continue
            relay(link, ended)


@contextmanager
def carry(port=PORT):
    ended = threading.Event()
    thread = threading.Thread(target=serve, args=(ended, port))
    thread.start()
    try:
        yield
    finally:
        ended.set()
        thread.join()
