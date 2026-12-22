"""The games a developer keeps on a real console: list, install and remove over USB."""
import contextlib
import re

from .devconsole import BoardError, boot
from . import usb
from .run import console, send, signer, studio_reply

GAME = re.compile(rb"dev (dev\.[a-z0-9][a-z0-9_-]{0,26}) (\d+\.\d+\.\d+) (\d+) (\d+) (game|driver)")


class Board:
    def __init__(self, conn, name):
        self.conn, self.name = conn, name
        self.prefix = b"arc:" if name == "heltec-v3" else b""

    def games(self):
        self.conn.write(self.prefix + b"y")
        rows = []
        while (reply := studio_reply(self.conn, None, 10, strict=True)) != b"dev end":
            if found := GAME.fullmatch(reply):
                ident, version, size, saves, kind = (part.decode() for part in found.groups())
                rows.append(dict(id=ident, game=ident[4:], version=version, bytes=int(size), saves=int(saves), kind=kind))
        return sorted(rows, key=lambda row: row["id"])

    def install(self, package, progress=lambda done, total: None):
        self.conn.write(self.prefix + b"N%d%s\n" % (len(package), signer(package)))
        send(self.conn, None, package, progress=progress)
        reply = studio_reply(self.conn, None, 60)
        if not reply.startswith(b"installed "):
            raise BoardError("refused", reply.decode(errors="replace")[:120])
        return reply.split()[1].decode()

    def remove(self, ident):
        if not GAME.fullmatch(b"dev " + ident.encode() + b" 0.0.0 0 0 game"):
            raise ValueError("Unknown developer game")
        self.conn.write(self.prefix + b"X" + ident.encode() + b"\n")
        reply = studio_reply(self.conn, None, 20, strict=True)
        if reply != b"removed " + ident.encode():
            raise BoardError("refused", reply.decode(errors="replace")[:120])


@contextlib.contextmanager
def connect(port):
    """Restarts the console into its developer mode. BoardError tells why it did not work."""
    with console(port) as conn:
        try:
            boot(conn)
        except BoardError as exc:
            if exc.code == "mode_off":
                usb.remember(port, "")
            raise
        heard = []
        ready = studio_reply(conn, None, 30, heard.append).split()
        if len(ready) == 2 and ready[0] == b"ready":
            usb.remember(port, ready[1].decode(errors="replace"))
        if "[dev] install-v1" not in heard:
            raise BoardError("old_system")
        if len(ready) != 2 or ready[0] != b"ready":
            raise BoardError("silent")
        yield Board(conn, ready[1].decode())
