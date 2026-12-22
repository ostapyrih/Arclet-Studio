"""One run of a virtual console: its screen, sound and buttons in the session's media mapping."""
from array import array
from collections import deque
from contextlib import ExitStack, contextmanager
import json
import mmap
from pathlib import Path
import re
import socket
import struct
import tempfile
import threading
import time

from . import air, devices, players
from .run import NoReply, Session, SYSTEM_PROFILES, deploy, development_header, emulator, emulator_binary, studio_reply

FRAME = 1 / 60
FRAMES = 4096  # of sound in one picture
SOUND = FRAMES * 4  # their bytes: left and right, 16 bits each


class Media:
    """Writes the mapping described in PROTOCOL.md, like the simulator does."""
    def __init__(self, path, pixels):
        self.file = open(path, "r+b", buffering=0)
        self.map = mmap.mmap(self.file.fileno(), 0)
        self.words = memoryview(self.map).cast("I")
        self.bytes, self.slot = pixels * 2, 8 + pixels * 2 + SOUND
        self.start, self.sequence = time.monotonic(), 0

    def publish(self, picture, sound):
        """`sound` is what one speaker plays, so it goes to both sides."""
        mono = array("h", sound)
        both = array("h", bytes(len(sound) * 2))
        both[::2] = both[1::2] = mono
        sound = both.tobytes()
        at = 8 + ((self.sequence + 1) & 1) * self.slot
        now = int((time.monotonic() - self.start) * 1000)
        self.map[at:at + 8] = struct.pack("=II", now, len(sound) // 4)
        self.map[at + 8:at + 8 + self.bytes] = picture
        self.map[at + 8 + self.bytes:at + 8 + self.bytes + len(sound)] = sound
        self.sequence += 1
        self.words[0] = self.sequence

    @property
    def buttons(self):
        return self.words[1]

    def close(self):
        self.words.release()
        self.map.close()
        self.file.close()


class Line:
    """The console's UART. The game's session and held buttons both write to it."""
    def __init__(self, conn):
        self.conn, self.lock, self.readline = conn, threading.Lock(), conn.readline

    def write(self, data):
        with self.lock:
            self.conn.write(data)


class Panel:
    """Copies the screen out of the console's memory and repeats buttons that are held."""
    def __init__(self, stack, media, kind, work):
        self.kind, self.file = kind, Path(work) / "pixels"
        self.sound, self.lock = deque(), threading.Lock()
        self.media = Media(media, kind.width * kind.height)
        stack.callback(self.media.close)
        self.listeners = {}
        for name in ("qmp", "pcm") if kind.audio else ("qmp",):
            listener = stack.enter_context(socket.socket())
            listener.bind(("127.0.0.1", 0))
            listener.listen(1)
            listener.settimeout(15)
            self.listeners[name] = listener
        self.ports = {name: s.getsockname()[1] for name, s in self.listeners.items()}
        self.ended = threading.Event()
        self.failure = None

    def connect(self, stack, line):
        links = {}
        for name, listener in self.listeners.items():
            try:
                links[name] = stack.enter_context(listener.accept()[0])
            except TimeoutError:
                raise ValueError("The emulator did not open its screen") from None
            listener.close()  # only this one emulator
        links["qmp"].settimeout(5)
        self.monitor = stack.enter_context(links["qmp"].makefile("rwb"))
        if "QMP" not in json.loads(self.monitor.readline()):
            raise ValueError("No display monitor from the emulator")
        self.command("qmp_capabilities")
        threads = [threading.Thread(target=self.screen), threading.Thread(target=self.keys, args=(line,))]
        if "pcm" in links:
            links["pcm"].settimeout(.5)
            threads.append(threading.Thread(target=self.listen, args=(links["pcm"],)))
        for thread in threads:
            thread.start()
            stack.callback(thread.join)
        stack.callback(self.ended.set)

    def command(self, name, **arguments):
        self.monitor.write(json.dumps(dict(execute=name, arguments=arguments)).encode() + b"\n")
        self.monitor.flush()
        while True:
            reply = json.loads(self.monitor.readline())
            if "error" in reply:
                raise ValueError(reply["error"]["desc"])
            if "return" in reply:
                return

    def listen(self, link):
        limit = FRAMES * 2
        while not self.ended.is_set():
            try:
                data = link.recv(4096)
            except TimeoutError:
                continue
            except OSError:
                return
            if not data:
                return
            with self.lock:
                self.sound.append(data)
                # Nobody took it for a while: old sound is of no use.
                while sum(map(len, self.sound)) > limit:
                    self.sound.popleft()

    def heard(self):
        with self.lock:
            data = b"".join(self.sound)
            self.sound.clear()
            if len(data) & 1:
                self.sound.append(data[-1:])
                data = data[:-1]
        return data

    def screen(self):
        size = self.kind.width * self.kind.height * 2
        last = None
        due = time.monotonic()
        try:
            while not self.ended.is_set():
                began = time.monotonic()
                self.command("pmemsave", val=0x20000000, size=size, filename=str(self.file))
                picture = self.file.read_bytes()
                cost, sound = time.monotonic() - began, self.heard()
                if len(picture) == size and (picture != last or sound):
                    self.media.publish(picture, sound)
                    last = picture
                # The console stands still while its screen is copied: leave it most of the time.
                due = max(due + FRAME, time.monotonic() + min(3 * cost, .2))
                self.ended.wait(due - time.monotonic())
        except (OSError, ValueError) as exc:
            if not self.ended.is_set():
                self.failure = str(exc) or type(exc).__name__

    def keys(self, line):
        # Apart from the screen: a slow copy would let go of a held button, and the game would see two presses.
        held = {}
        while not self.ended.wait(.01):
            try:
                self.press(line, held)
            except OSError:
                return  # the emulator has gone; its session says so

    def press(self, line, held):
        """The firmware holds a key for 150 ms, so a held button is sent again before that."""
        mask, now = self.media.buttons, time.monotonic()
        for bit in range(16):
            if mask >> bit & 1:
                if now >= held.get(bit, 0):
                    line.write(bytes([0x80 + bit]))
                    held[bit] = now + .06
            else:
                held.pop(bit, None)


@contextmanager
def session(params, emit):
    """Starts a virtual console with a game, or with its own home screen, and yields the session."""
    ident = params["device"]
    data = devices.read(ident)
    kind, path = devices.HARDWARE[data["hardware"]], devices.folder(ident)
    package = Path(params["package"]).read_bytes() if params.get("package") else None
    development = None
    if params.get("development") and params["service"]:
        development = development_header(package, params["development"], params["version"], params["service"], "esp32s3")

    said = set()

    def log(text):
        if text.startswith("[dev] "):
            said.add(text)
        if text:
            emit("log", source="console", text=text[:400])
        if version := re.fullmatch(r"Arclet (\d+\.\d+\.\d+), system_[ab]", text):
            devices.booted(ident, version[1])

    def start(stack, patience):
        work = stack.enter_context(tempfile.TemporaryDirectory(prefix="arclet-panel-"))
        panel = Panel(stack, params["media"], kind, work)
        profile = SYSTEM_PROFILES[data["hardware"]]
        conn, proc = stack.enter_context(emulator(
            emulator_binary(profile, official=True), True, data["hardware"], profile, official=True,
            battery=80, flash=path / devices.FLASH, ports=panel.ports))
        line = Line(conn)
        panel.connect(stack, line)
        ready = studio_reply(line, proc, patience, log)
        if ready.split() != [b"ready", profile.env.encode()]:
            raise ValueError("This console has an unexpected system. Reset it in the Device Manager")
        return panel, line, proc, ready, profile

    with ExitStack() as stack:
        stack.enter_context(devices.hold(ident))
        stack.enter_context(air.carry())
        # Rarely an emulator stops while the system starts: one more start helps where waiting does not.
        first = ExitStack()
        try:
            panel, line, proc, ready, profile = start(first, 30)
        except NoReply:
            first.close()
            log("The console did not start. Starting it again")
            try:
                panel, line, proc, ready, profile = start(stack, 90)
            except NoReply:
                raise ValueError("The console did not start. Reset it in the Device Manager") from None
        except BaseException:
            first.close()
            raise
        else:
            stack.push(first)
        info, prefix = None, b""
        if params.get("development"):
            if players.CAPABILITY not in said:
                raise ValueError("Development needs a newer Arclet OS on this console. Update it, or reset it in the Device Manager")
            if data.get("account") == "own":
                players.sign_out(line, proc)
            else:
                number = params.get("player") or 1
                players.sign_in(line, proc, number)
                log(f"Signed in as Player {number}")
        if package:
            from arclet_compat import parse
            info = parse(package).info()
            prefix = deploy(line, proc, package, None, profile.env, on_log=log, ready=ready, development=development, said=said)
        player = None
        if development:
            prefix, player = prefix
        game = Session(line, proc, prefix, compatibility=info)
        game.player = player
        game.panel = panel
        yield game
