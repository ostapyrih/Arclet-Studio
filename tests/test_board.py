"""A developer's games on a real console, against a scripted serial line."""
from contextlib import nullcontext
from pathlib import Path
import re
from unittest import TestCase
from unittest.mock import patch

from arclet_studio import agent, board
from arclet_studio.devconsole import BoardError


class Console:
    """The console's side of the cable (os/kernel/kernel.cpp, os/port/esp32/system.cpp)."""
    rts = False

    def __init__(self, mode="on", system="new"):
        self.out, self.games, self.mode, self.system = [], {}, mode, system
        self.staged, self.header = None, None

    def reset_input_buffer(self):
        self.out.clear()

    def say(self, *lines):
        self.out += [line.encode() + b"\n" for line in lines]

    def readline(self):
        return self.out.pop(0) if self.out else b""

    def write(self, data):
        if data == b"--arclet-dev\n":
            if self.mode == "off":
                self.say("rst:0x1", "[dev] off: turn developer mode on in Settings > About")
            elif self.mode == "on":
                self.say("[dev] ready", *["[dev] install-v1"] * (self.system == "new"), "[studio] ready breadboard-mono")
                self.mode = "started"
        elif self.staged is not None:
            self.staged += data
            self.ask()
        elif data[:1] == b"N":
            self.header, self.staged = int(data[1:].split()[0]), b""
            self.ask()
        elif data == b"y":
            self.say("[net] noise", *(f"[studio] dev {name} 0.1.0 {len(blob)} 12 game" for name, blob in self.games.items()),
                     "[studio] dev end")
        elif data[:1] == b"X":
            name = data[1:].decode().strip()
            self.say("[studio] " + (f"removed {name}" if self.games.pop(name, None) else f"rejected: no such developer game {name}"))

    def ask(self):
        left = self.header - len(self.staged)
        if left:
            return self.say(f"[studio] send {len(self.staged)} {min(512, left)}")
        self.games["dev.garden"], self.staged = self.staged, None
        self.say("[studio] installed dev.garden")


class Boards(TestCase):
    def connect(self, line):
        return patch.multiple(board, console=lambda port: nullcontext(line), signer=lambda package: b"")

    def test_install_list_and_remove(self):
        line, steps = Console(), []
        with self.connect(line), board.connect("COM3") as console:
            self.assertEqual(console.games(), [])
            package = bytes(range(256)) * 5
            self.assertEqual(console.install(package, lambda done, total: steps.append((done, total))), "dev.garden")
            self.assertEqual(line.games["dev.garden"], package)
            self.assertEqual(steps[-1], (1280, 1280))
            self.assertEqual(console.games(), [dict(id="dev.garden", game="garden", version="0.1.0", bytes=1280, saves=12, kind="game")])
            with self.assertRaises(ValueError):
                console.remove("garden\nT5")
            console.remove("dev.garden")
            self.assertEqual(console.games(), [])
            with self.assertRaises(BoardError) as failed:
                console.remove("dev.garden")
            self.assertEqual(failed.exception.code, "refused")

    def test_says_why_a_console_cannot_be_used(self):
        clock = iter(range(1000))
        for line, code in ((Console("off"), "mode_off"), (Console("dead"), "silent"), (Console(system="old"), "old_system")):
            with self.connect(line), patch("arclet_studio.devconsole.time.monotonic", lambda: next(clock)), \
                    patch("arclet_studio.devconsole.time.sleep"), self.assertRaises(BoardError) as failed:
                with board.connect("COM3"):
                    self.fail("connected")
            self.assertEqual(failed.exception.code, code)

    def test_every_question_to_a_person_has_its_words(self):
        words = (Path(__file__).parents[1] / "desktop/lib/strings.dart").read_text("utf-8")
        asked = {name for name, rule in agent.POLICY.items() if callable(rule)}
        self.assertEqual(asked - set(re.findall(r"'ask\.([a-z.]+)'", words)), set())
        self.assertEqual(set(BoardError.TEXT) - {"refused"}, set(re.findall(r"'board\.([a-z_]+)'", words)))
