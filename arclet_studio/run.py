"""Build, launch and profile a game on an emulated ESP32 or a USB console."""
import argparse
import hashlib
from contextlib import contextmanager, ExitStack
from dataclasses import dataclass
from . import platform_io, usb
import os
import queue
import re
import select
import socket
from pathlib import Path
from typing import NamedTuple
import shutil
import subprocess
import sys
import tempfile
import threading
import time




def firmware_root():
    from arclet_sdk import home
    return Path(os.environ.get("ARCLET_STUDIO_FIRMWARE", home() / "studio/firmware")).resolve()


class Profile(NamedTuple):
    env: str
    machine: str
    flash_mb: int
    description: str
    boot_profile: int = 0

    @property
    def build_dir(self):
        return firmware_root() / self.env


PROFILES = {
    "breadboard-mono": Profile("studio-breadboard-mono", "esp32", 4, "WROOM-32, 520 KiB SRAM, no PSRAM, SH1106 128x64"),
    "breadboard-color": Profile("studio-breadboard-color", "esp32", 4, "WROOM-32, 520 KiB SRAM, no PSRAM, color 128x64"),
    "h1": Profile("studio-h1", "esp32s3", 16, "H1 rev 1, 8 MiB octal PSRAM, color 320x240"),
    "kodeck-v05": Profile("studio-kodeck-v05", "esp32s3", 16, "Kodeck v0.5, 8 MiB octal PSRAM, color 320x240"),
    "esp32": Profile("studio-esp32", "esp32", 4, "Original Studio color 160x120"),
}
SYSTEM_PROFILES = {
    "breadboard-mono": Profile("studio-s3", "esp32s3", 16, "Studio S3, Mono OLED 128x64", 2),
    "h1": Profile("studio-s3", "esp32s3", 16, "Studio S3, H1 color 320x240", 1),
    "kodeck-v05": Profile("studio-s3", "esp32s3", 16, "Studio S3, Kodeck color 320x240", 0),
}
DEFAULT_PROFILE = "breadboard-mono"


def usb_lines(readline):
    """PySerial can return half a protocol line on timeout. Keep it until LF."""
    pending = bytearray()

    def read():
        part = readline()
        if not part:
            return b""
        if len(pending) + len(part) > 65536:
            raise UsbRunError("USB line too long. Check the selected port and cable.")
        pending.extend(part)
        if not part.endswith(b"\n"):
            return b""
        line = bytes(pending)
        pending.clear()
        return line

    return read


@contextmanager
def console(port):
    import serial
    with serial.Serial(port=None, baudrate=115200, timeout=0.2, write_timeout=5) as conn:
        conn.port = port
        conn.dtr = conn.rts = False
        conn.open()
        conn.readline = usb_lines(conn.readline)
        yield conn


def emulator_binary(profile, *, official=False):
    binary = shutil.which(os.environ.get("ARCLET_QEMU", "qemu-system-xtensa"))
    if not binary:
        raise ValueError("Install the emulator in Studio, or set ARCLET_QEMU to Espressif's qemu-system-xtensa.")
    if not official:
        factory = profile.build_dir / "firmware.factory.bin"
        if not factory.is_file():
            raise ValueError(f"Missing developer emulator image: {factory}. Set ARCLET_STUDIO_FIRMWARE.")
    return binary


class QemuConsole:
    """Line-oriented UART over a loopback socket; keep partial lines across timeouts.

    Not over stdio: there QEMU for Windows drops every carriage return, so a game arrives damaged."""
    def __init__(self, link):
        self.link = link
        self.buffer = bytearray()

    def readline(self):
        while b"\n" not in self.buffer:
            if not select.select([self.link], [], [], .2)[0]:
                return b""
            try:
                chunk = self.link.recv(8192)
            except ConnectionError:
                chunk = b""
            if not chunk:
                raise ValueError("QEMU closed its UART.")
            self.buffer.extend(chunk)
        line, _, rest = self.buffer.partition(b"\n")
        self.buffer = rest
        return bytes(line) + b"\n"

    def write(self, data):
        self.link.sendall(data)


class Line:
    """The console's UART. The game's session, held buttons and Local services all write to it."""
    def __init__(self, conn):
        self.conn, self.lock, self.readline = conn, threading.Lock(), conn.readline
        self.port = getattr(conn, "port", None)

    def write(self, data):
        with self.lock:
            self.conn.write(data)


@contextmanager
def listener(timeout=15):
    """A loopback port for one connection of an emulator started next."""
    with socket.socket() as server:
        server.bind(("127.0.0.1", 0))
        server.listen(1)
        server.settimeout(timeout)
        yield server


@contextmanager
def emulator(binary, headless, name, profile, monitor=None, isolated=False, *, filesystem=None, icount=False,
             sd_card=None, battery=None, audio=None, official=False, flash=None, ports=None):
    """`flash` is the image of a virtual console. `ports` are the loopback listeners QEMU calls for
    its monitor and its sound: they work on every system, unlike inherited file descriptors."""
    if filesystem is not None and not isolated:
        raise ValueError("A seeded filesystem requires isolated emulator flash.")
    from arclet_sdk import home
    folder = home() / "studio/flash"
    folder.mkdir(parents=True, exist_ok=True)
    capacity = profile.flash_mb << 20
    with ExitStack() as stack:
        if isolated:
            folder = Path(stack.enter_context(tempfile.TemporaryDirectory(prefix="arclet-test-")))
        suffix = "" if official or isolated else "-local"
        flash = flash or folder / f"{name}{suffix}.bin"
        lock = stack.enter_context(flash.with_suffix(".lock").open("a"))
        try:
            platform_io.lock_flash(lock)
        except BlockingIOError:
            raise ValueError("The Studio emulator is already running.") from None
        if official:
            from .studio_factory import atomic_write, check_layout, official_factory
            if flash.exists():
                if not check_layout(flash):
                    raise ValueError(f"{flash} has a legacy or invalid layout; it was not changed. "
                                     "Back up and migrate it before using the signed Studio firmware.")
            else:
                root_key = Path(__file__).with_name("studio-project.pub")
                seed = official_factory(home() / "studio/factories", root_key)
                atomic_write(flash, seed + b"\xff" * (capacity - len(seed)))
        else:
            factory = (profile.build_dir / "firmware.factory.bin").read_bytes()
            # Both partition layouts start NVS at 0x9000 and OTA data at 0xe000.
            # Update only boot code, OTA data and system_a, keeping games and saves.
            if not flash.exists():
                flash.write_bytes(b"\xff" * capacity)
            system_b = 0x310000 if profile.machine == "esp32s3" else 0x190000
            if flash.stat().st_size != capacity or not 0x10000 < len(factory) <= system_b:
                raise ValueError(f"Invalid emulator flash layout: {flash}")
            with flash.open("r+b") as image:
                image.seek(0x8000)
                if b"games\0" in image.read(4096) and b"fs\0" in factory[0x8000:0x9000]:
                    raise ValueError(f"Back up and migrate {flash} first. See os/STORAGE.md")
                image.seek(0)
                image.write(factory[:0x9000])
                image.seek(0xe000)
                image.write(factory[0xe000:])
                if filesystem is not None:
                    offset, contents = filesystem
                    if offset < system_b or offset + len(contents) > capacity:
                        raise ValueError("The filesystem does not fit in emulator flash.")
                    image.seek(offset)
                    image.write(contents)
        uart = stack.enter_context(listener(.2))
        args = [binary, "-M", profile.machine, "-monitor", "none",
                "-chardev", f"socket,id=uart,host=127.0.0.1,port={uart.getsockname()[1]},server=off,nodelay=on",
                "-serial", "chardev:uart",
                 "-nic", "none" if isolated else "user,model=open_eth",
                "-drive", f"file={flash},if=mtd,format=raw", "-no-reboot"]
        if isolated and icount:
            args += ["-icount", "shift=3,sleep=off"]
        # Interactive default leaves icount off: ESP timers follow elapsed host time while the VM runs.
        # Desktop scheduling can starve one vCPU past the timer-group watchdog
        # deadline. Suppress that peripheral in QEMU, not in board firmware.
        args += ["-global", f"driver=timer.{profile.machine}.timg,property=wdt_disable,value=true"]
        if profile.machine == "esp32s3":
            efuse = flash.with_suffix(".efuse")
            if not efuse.exists():
                data = bytearray(1024)
                data[64] = 1  # S3 factory ADC calibration version in BLK2
                efuse.write_bytes(data)
            args += ["-m", "8M", "-global", "ssi_psram.is_octal=true",
                     "-drive", f"file={efuse},if=none,format=raw,id=efuse",
                     "-global", "driver=nvram.esp32s3.efuse,property=drive,value=efuse"]
        if headless:
            args += ["-display", "none"]
        fds = []
        if ports:
            args += ["-chardev", f"socket,id=studio,host=127.0.0.1,port={ports['qmp']},server=off",
                     "-mon", "chardev=studio,mode=control"]
        if monitor:
            args += ["-chardev", f"socket,id=studio,fd={monitor.fileno()}", "-mon", "chardev=studio,mode=control"]
            fds.append(monitor.fileno())
        if profile.env in ("studio-s3", "studio-kodeck-v05"):
            # Matches studio_peripherals.h. Load just beyond the visible framebuffer.
            config = 0x41430000 | (profile.boot_profile << 12) | (0xff if battery is None else battery)
            if sd_card is not None:
                try:
                    with sd_card.open("xb") as image:
                        image.truncate(64 << 20)
                except FileExistsError:
                    if not sd_card.is_file():
                        raise ValueError(f"SD image must be a regular file: {sd_card}") from None
                config |= 1 << 8
                filename = str(sd_card.resolve()).replace(",", ",,")
                args += ["-drive", f"file={filename},if=sd,format=raw"]
            if ports and "pcm" in ports:
                config |= 1 << 10
                args += ["-chardev", f"socket,id=pcm,host=127.0.0.1,port={ports['pcm']},server=off",
                         "-serial", "chardev:pcm"]
            if audio is not None:
                config |= 1 << 10
                args += ["-chardev", f"socket,id=pcm,fd={audio.fileno()}", "-serial", "chardev:pcm"]
                fds.append(audio.fileno())
            args += ["-device", f"loader,addr=0x20030000,data={config:#x},data-len=4"]
        proc = stack.enter_context(subprocess.Popen(args, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                                                    **platform_io.child_fds(fds)))
        if monitor:
            monitor.close()
        if audio is not None:
            audio.close()
        try:
            yield QemuConsole(stack.enter_context(connection(uart, proc))), proc
        finally:
            if proc.poll() is None:
                proc.terminate()
            try:
                proc.wait(timeout=3)
            except subprocess.TimeoutExpired:
                proc.kill()
                proc.wait()


def connection(server, proc, timeout=30):
    """The emulator's side of a listener, or why it did not come."""
    deadline = time.monotonic() + timeout
    while True:
        try:
            link = server.accept()[0]
            server.close()  # only this one emulator
            link.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
            link.settimeout(None)
            return link
        except TimeoutError:
            if proc.poll() is not None:
                raise ValueError("QEMU exited before launch.") from None
            if time.monotonic() > deadline:
                raise ValueError("The emulator did not start in time.") from None


class NoReply(ValueError):
    """The console said nothing to Studio in time."""


def studio_reply(conn, proc, timeout=20, on_log=None, *, strict=False):
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        if proc and proc.poll() is not None:
            raise ValueError("QEMU exited before launch.")
        line = conn.readline()
        if b"[studio] " in line and (not strict or line.startswith(b"[studio] ")):
            reply = line.split(b"[studio] ", 1)[1].strip()
            if not reply.startswith(b"memory:"):  # the sizes a virtual console reports before it is ready
                return reply
        if b"Guru Meditation Error" in line or b"assert failed:" in line:
            crashed(conn, on_log)
            raise ValueError(line.decode(errors="replace").strip())
        if on_log and line and not line.startswith(b"[profile]"):
            on_log(line.decode(errors="replace").rstrip())
    raise NoReply("No Studio reply. Use current developer firmware, the correct USB port and a free serial console.")


def crashed(conn, on_log):
    """Registers and the backtrace follow a crash: they tell where it was."""
    until = time.monotonic() + 1.5
    while on_log and time.monotonic() < until:
        line = conn.readline().decode(errors="replace").strip()
        if line:
            on_log(line)
        if line.startswith(("ELF file", "Rebooting")):
            break


class UsbRunError(ValueError):
    """Fixed diagnostics only. Never include a serial line or an exception message."""


# Match entire firmware replies. Never interpolate untrusted USB text in a diagnostic.
def usb_refusal(reply, sent, total):
    if reply == b"error: games volume full":
        return UsbRunError("The console has no space for the upload. Check Storage and the SD card.")
    if reply in (b"rejected: needs a newer Arclet OS", b"rejected: needs an interface this system does not have",
                 b"rejected: ABI version mismatch"):
        return UsbRunError("The game needs a newer system or interface. Update Arclet OS in Settings.")
    if reply in (b"rejected: truncated image", b"rejected: signature does not match (damaged or modified)"):
        return UsbRunError("The console received a damaged or incomplete package. Rebuild and check the USB cable.")
    if reply in (b"rejected: signed with an unknown key", b"rejected: unsigned module (allowed only in developer mode)"):
        return UsbRunError("The console did not accept the game signature. Rebuild using this Studio's developer key.")
    if reply in (b"rejected: does not run on this screen", b"rejected: no code for this chip in the module",
                 b"rejected: needs controls this console does not have", b"rejected: needs hardware this console does not have"):
        return UsbRunError("This build does not support the connected console's hardware. Check the game targets.")
    if reply in (b"rejected: not enough executable RAM for code", b"rejected: not enough DRAM for data",
                 b"rejected: no large enough contiguous DRAM block for game data"):
        return UsbRunError("The console has insufficient free RAM to load this game.")
    if reply == b"rejected: invalid game ID, system app or file publication":
        return UsbRunError("The console could not publish the upload. Check the game ID and free space in Storage.")
    if sent < total:
        return UsbRunError(f"USB upload stopped after {sent} of {total} bytes. Check the cable and console storage.")
    return UsbRunError("The console did not confirm launch after the USB upload. Check Arclet OS and Storage.")


class DevelopmentError(ValueError):
    """Fixed diagnostics safe to forward to Studio."""


def build_key(path=None):
    """Whose key signed a build: the server's lies beside its build, a local one has the key of this developer."""
    beside = Path(path).with_suffix(".pub") if path else None
    if beside is None or not beside.is_file():
        from arclet_sdk import home
        beside = home() / "keys/dev.pub"
    return beside.read_text("ascii").strip()


def development_header(package, project, version, service="database", chip="esp32", path=None):
    if service not in ("database", "storage"):
        raise DevelopmentError("Unsupported Development service")
    storage = service == "storage"
    permission = "cloud-files" if storage else "cloud-database"
    from arclet_compat import parse
    try:
        parsed = parse(package, signed=True)
        info = parsed.info()
        key = build_key(path)
    except (ValueError, OSError) as exc:
        raise DevelopmentError("Build a signed Development package with this SDK first") from exc
    tail = package[parsed.body_end:]
    if (info["kind"] != "game" or info["id"] != project or chip not in info["arch"] or permission not in info["permissions"]
            or ".".join(map(str, info["version"])) != version
            or len(tail) != 72 or tail[:4] != b"ARSG" or not re.fullmatch("[a-f0-9]{64}", key)
            or tail[4:8].hex() != key[:8]):
        raise DevelopmentError("Expected this project's signed Development build for this console")
    major, minor, patch = info["version"]
    digest = hashlib.sha512(package).hexdigest()
    header = f"{'Z' if storage else 'V'}{len(package)} {key} {digest}\n".encode()
    proof = f"verified{'-files' if storage else ''} {project} {(major << 16) | (minor << 8) | patch} {digest} ".encode()
    return header, proof


def signer(package, path=None):
    """The key of a build: a release console runs it once when it comes with its key."""
    try:
        key = build_key(path)
    except OSError:
        return b""
    tail = package[-72:]
    known = re.fullmatch("[a-f0-9]{64}", key) and tail[:4] == b"ARSG" and tail[4:8].hex() == key[:8]
    return b" " + key.encode() if known else b""


def send(conn, proc, package, on_log=None, progress=None):
    """The console asks for one piece at a time, as much as its buffer holds."""
    offset = 0
    while offset < len(package):
        try:
            reply = studio_reply(conn, proc, on_log=on_log)
        except NoReply:
            if proc:
                raise
            raise UsbRunError(f"USB timed out after sending {offset} of {len(package)} bytes.") from None
        fields = reply.split()
        if (len(fields) != 3 or fields[0] != b"send" or fields[1] != str(offset).encode()
                or not fields[2].isdigit() or len(fields[2]) > 3):
            if not proc:
                raise usb_refusal(reply, offset, len(package))
            raise ValueError(f"Upload refused: {reply.decode(errors='replace')}")
        count = int(fields[2])
        if not 0 < count <= min(512, len(package) - offset):
            if not proc:
                raise UsbRunError("Invalid USB upload block length. Check the cable and Arclet OS version.")
            raise ValueError("Invalid upload chunk length.")
        conn.write(package[offset:offset + count])
        offset += count
        if progress:
            progress(offset, len(package))


def deploy(conn, proc, package, installed=None, expected_board=None, *, on_log=None, development=None, ready=None, said=(), local=False, path=None):
    """`said` is what the console wrote before `ready`, when the caller has read that already.
    `path` is where the package lies: the key of a server's build is beside it."""
    capability = "[dev] files-v1" if development and development[0].startswith(b"Z") else "[dev] database-v1"
    said = set(said)

    def greeting(line):
        said.add(line)
        if on_log:
            on_log(line)

    ready = (ready or studio_reply(conn, proc, 90 if proc else 30, greeting)).split()
    if development and (installed or capability not in said):
        raise DevelopmentError("Development needs a newer Arclet OS on this console. Update it, or reset the virtual console")
    if len(ready) != 2 or ready[0] != b"ready":
        if not proc:
            raise UsbRunError("Unexpected USB handshake. Check the selected port and Arclet OS version.")
        raise ValueError(f"Unexpected Studio greeting: {ready!r}")
    if local and "[dev] local-v1" not in said:
        raise DevelopmentError("Local services need Arclet OS 0.2.26 or newer on this console. Update it in Settings, or reset the virtual console")
    if expected_board and ready[1] != expected_board.encode():
        raise ValueError(f"Expected {expected_board} firmware, got {ready[1].decode(errors='replace')}.")
    if not proc:
        usb.remember(getattr(conn, "port", None), ready[1].decode(errors="replace"))
    prefix = b"arc:" if ready[1] == b"heltec-v3" else b""
    if development:
        conn.write(development[0])
    elif installed:
        conn.write(prefix + b"I" + installed.encode("ascii") + b"\n")
    else:
        conn.write(prefix + b"%s%d%s\n" % (b"K" if local else b"T", len(package), signer(package, path)))
    send(conn, proc, package, on_log)
    if development:
        try:
            reply = studio_reply(conn, proc, 60, on_log, strict=True)
            if re.fullmatch(rb"denied -?[0-9]{1,3}", reply):
                status = int(reply.split()[1])
                if status == -96:
                    raise DevelopmentError("Development offline. Check the network of the console.")
                if status == -100:
                    raise DevelopmentError("Development unavailable. Sign in to Arclet ID on the console and check the build.")
                raise DevelopmentError(f"Development access denied ({status})")
            if not reply.startswith(development[1]) or reply[len(development[1]):] not in (b"0", b"1", b"2", b"3"):
                raise DevelopmentError("Console did not verify this Development build")
            return prefix, int(reply[-1:]) + 1
        except BaseException:
            conn.write(b"qO")
            raise
    try:
        reply = studio_reply(conn, proc, 45, on_log)
    except NoReply:
        if proc:
            raise
        raise UsbRunError("USB timed out waiting for the console to confirm launch.") from None
    if not reply.startswith(b"launch "):
        if not proc:
            raise usb_refusal(reply, len(package), len(package))
        raise ValueError(f"Game was not launched: {reply.decode(errors='replace')}")
    if on_log:
        on_log(f"{ready[1].decode()}: {reply.decode()} (live profiler)")
    return prefix


class Session:
    """Terminal-independent native session; GUI adapters can poll or send input."""
    extended = b"XY12345678FHTGJ;IK"
    on_log = None

    def __init__(self, conn, proc, prefix, profile=None, *, compatibility=None):
        self.conn, self.proc, self.prefix = conn, proc, prefix
        self.enabled = {"h1": self.extended, "kodeck-v05": b"XY12FHTG"}.get(profile, b"")
        self.exit_code = None
        self.compatibility = compatibility

    def send_input(self, key):
        if len(key) != 1:
            raise ValueError("Expected one input byte")
        if key in b"UDLRABQ":
            self.conn.write(self.prefix + (b"q" if key == b"Q" else key))
        elif key in self.enabled:
            self.conn.write(bytes([0x86 + self.extended.index(key)]))

    def poll(self):
        if self.exit_code is not None:
            return ""
        if self.proc and self.proc.poll() is not None:
            raise ValueError("QEMU closed.")
        line = self.conn.readline().decode(errors="replace").strip()
        if line.startswith("[studio] exit "):
            self.exit_code = int(line.split()[-1])
        elif reset := re.match(r"rst:0x[0-9a-f]+ \((\w+)\)", line):
            # The console started again, so the game is gone and nobody will report its exit.
            if re.search("WDT|BROWN|PANIC|GLITCH", reset[1]):
                raise ValueError(f"The console restarted by itself: {reset[1]}")
            if self.on_log:
                self.on_log("The console was reset. The game is closed")
            self.exit_code = 0
        if "Guru Meditation Error" in line or line.startswith("assert failed:"):
            crashed(self.conn, self.on_log)
            raise ValueError(line)
        return line

    def stop(self):
        if not getattr(self, "_stop_sent", False) and self.exit_code is None and (not self.proc or self.proc.poll() is None):
            self.conn.write(self.prefix + b"q" + self.prefix + b"O")
            self._stop_sent = True


def play(session, resolve, profile=None):
    print("Terminal controls: U/D/L/R, A/B, Q = HOME. Ctrl-C ends the session.", flush=True)
    if profile == "h1":
        print("H1: X/Y, 1/2=L1/R1, 3/4=L2/R2, 5/6=Start/Select, 7/8=L3/R3;"
              " F/H/T/G=left stick, J/;/I/K=right stick.", flush=True)
    elif profile == "kodeck-v05":
        print("Kodeck: X/Y, 1/2=L/R; F/H/T/G also moves the stick.", flush=True)
    with ExitStack() as stack:
        read_key = platform_io.keyboard(stack)
        try:
            while session.exit_code is None:
                key = read_key()
                if key:
                    session.send_input(key.upper())
                line = session.poll()
                if not line:
                    continue
                print(line, flush=True)
                if resolve and " native_alloc " in line and " pc=" in line:
                    print("  " + " <- ".join(resolve(pc) for pc in line.split(" pc=")[1].split(",")), flush=True)
            return session.exit_code
        except KeyboardInterrupt:
            session.stop()
            raise


def game_package(package, parsed):
    if parsed.manifest["kind"] != "game":
        raise ValueError("Isolated simulation requires an ordinary game package")
    return package[:parsed.body_end]


def test_package(package):
    # Studio's developer firmware can load an unsigned ordinary game. Only
    # remove the signing envelope; leave all tested code and metadata intact.
    if len(package) < 284:
        raise ValueError("Expected an Arclet game package")
    from arclet_compat import parse
    return game_package(package, parse(package))


@dataclass(frozen=True)
class NativeRequest:
    """A trusted project/package or an installed game on a selected target."""

    game: Path | None = None
    installed: str | None = None
    profile: str | None = None
    port: str | None = None
    isolated: bool = False
    headless: bool = True
    sd_card: Path | None = None
    battery: int | None = None
    development: tuple[str, str, str] | None = None
    local: bool = False  # the caller answers the services of the game (link.py)

    def validate(self):
        if self.development and (not self.port or not self.game or self.installed or self.profile):
            raise DevelopmentError("Development requires a package and a USB port")
        target = self.profile or DEFAULT_PROFILE
        if target not in PROFILES:
            raise ValueError(f"Unknown Studio profile: {target}")
        if bool(self.game) == bool(self.installed):
            raise ValueError("Specify a project/package or an installed game ID")
        if self.installed and not re.fullmatch(r"[a-z0-9][a-z0-9_-]{0,26}", self.installed):
            raise ValueError("Invalid installed game ID")
        if self.profile and self.port:
            raise ValueError("Choose an emulator profile or a USB port, not both")
        if self.isolated and (self.port or not self.game or self.sd_card):
            raise ValueError("Isolated testing requires a game on QEMU without an SD image")
        if (self.sd_card or self.battery is not None) and target != "kodeck-v05":
            raise ValueError("SD card and battery settings require the Kodeck profile")
        if self.battery is not None and not 0 <= self.battery <= 100:
            raise ValueError("Battery must be between 0 and 100")
        return target


@contextmanager
def native_session(request, *, on_log=None, audio=None):
    """Launch a trusted game and yield a session independent of keyboard, stdout or GUI.

    Enter from a worker thread: build and startup are blocking. Supply an
    on_log callback for startup; after ready, poll() returns console lines
    with an exit_code on completion. send_input(b"Q") requests HOME. The
    context owns the transport and closes it even on a failed launch.
    """
    name = request.validate()
    profile = PROFILES[name]
    path = Path(request.game) if request.game else None
    if path and path.is_dir():
        from arclet_sdk import Project
        path = Project.open(path).build()
    if path and (not path.is_file() or path.suffix != ".arc"):
        raise ValueError("Expected a game project directory or an .arc package")
    package = path.read_bytes() if path else b""
    if path and not package:
        raise ValueError("Empty game package")
    development = development_header(package, *request.development, path=path) if request.development else None
    info = None
    if package:
        from arclet_compat import parse, summary
        parsed = parse(package)
        info = parsed.info()
        if request.port and not (development or request.local) and {"cloud-database", "cloud-files"}.intersection(info["permissions"]):
            raise DevelopmentError("Run a game with Cloud Data from Studio: it answers its services")
        if request.isolated:
            package = game_package(package, parsed)
        if on_log:
            on_log(summary(info))
    with ExitStack() as stack:
        if request.port:
            from .devconsole import boot
            conn = stack.enter_context(console(request.port))
            proc = None
            boot(conn)
            conn = Line(conn)
        else:
            battery = request.battery if request.battery is not None else (80 if name == "kodeck-v05" else None)
            conn, proc = stack.enter_context(emulator(
                emulator_binary(profile), request.headless, name, profile,
                isolated=request.isolated, sd_card=request.sd_card, battery=battery, audio=audio))
        player = None
        if development:
            prefix, player = deploy(conn, proc, package, development=development)
        else:
            prefix = deploy(conn, proc, package, request.installed, profile.env if proc else None, on_log=on_log,
                            local=request.local, path=path)
        session = Session(conn, proc, prefix, name if proc else None, compatibility=info)
        session.player, session.prefix = player, prefix
        try:
            yield session
        finally:
            # For a USB game close the developer game/profiler without terminating
            # the firmware. QEMU below is always terminated by its owning context.
            if not proc:
                try:
                    session.stop()
                except OSError:
                    pass


def terminal_log(line):
    print(line, flush=True)


def development(root, port, service=None):
    """The Development run of Studio from a terminal: the same Core, build and checks."""
    from .core import Core
    events = queue.Queue()
    core = Core(events.put)
    try:
        core.open(root)
        core.environment_set("Development")
        methods = core.methods()
        methods["release.fetch"]()
        while (event := events.get())["event"] != "release":
            pass
        if event.get("reason"):
            raise ValueError(event["reason"])
        if event.get("changed"):
            print("The sources here differ from the uploaded ones; running the server's build", file=sys.stderr)
        methods["session.start"](target="usb", port=port, service=service)
        while True:
            event = events.get()
            if event["event"] == "failed":
                raise ValueError(event.get("reason") or "The run failed")
            if event["event"] in ("finished", "cancelled"):
                return event.get("exitCode") or 0
            if event["event"] == "running":
                print(f"Development on {port}; Ctrl+C to stop", flush=True)
            elif event["event"] == "log":
                print(event["text"], flush=True)
    finally:
        core.close()


def keep(args):
    """The developer's games on a real console, from a terminal."""
    from . import board
    package = None
    if args.install:
        path = args.game
        if path.is_dir():
            from arclet_sdk import Project
            path = Project.open(path).build()
        package = Path(path).read_bytes()
    with board.connect(args.port) as console:
        if package:
            print(f"Installed {console.install(package)} on {console.name}")
        elif args.remove:
            ident = args.remove if args.remove.startswith("dev.") else "dev." + args.remove
            console.remove(ident)
            print(f"Removed {ident} and its saves")
        else:
            for row in console.games():
                print(f"{row['id']:32} {row['version']:10} {row['bytes'] // 1024} KB, saves {row['saves']} B")
    return 0


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("game", nargs="?", type=Path, help="Game source directory or built .arc")
    parser.add_argument("--installed", metavar="ID", help="Launch an existing library ID, including an installed MIDlet")
    parser.add_argument("--port", help="Run on this USB serial device instead of QEMU")
    action = parser.add_mutually_exclusive_group()
    action.add_argument("--install", action="store_true", help="With --port: keep the game on the console, which is in developer mode")
    action.add_argument("--games", action="store_true", help="With --port: list the developer's games on the console")
    action.add_argument("--remove", metavar="ID", help="With --port: remove one of them with its saves")
    parser.add_argument("--development", action="store_true",
                        help="With --port: run the server's build of this version in Development, as Studio does")
    parser.add_argument("--service", choices=("database", "storage"), help="Development service, when the game declares both")
    parser.add_argument("--devices", action="store_true", help="List serial devices and exit")
    parser.add_argument("--profiles", action="store_true", help="List emulator boards and exit")
    parser.add_argument("--profile", choices=PROFILES, help=f"Emulator board (default: {DEFAULT_PROFILE})")
    parser.add_argument("--headless", action="store_true", help="QEMU without a display window")
    parser.add_argument("--local-firmware", action="store_true",
                        help="Use explicit prebuilt developer firmware for a system launch")
    parser.add_argument("--test-build", action="store_true", help="Test a downloaded game in fresh offline Studio flash")
    parser.add_argument("--sd-card", metavar="IMAGE", type=Path, help="Kodeck: mount a FAT image or create a 64 MiB card")
    parser.add_argument("--battery", metavar="PERCENT", type=int, help="Kodeck: set battery level (default: 80)")
    parser.add_argument("--mute", action="store_true", help="Kodeck: disable audio playback")
    parser.add_argument("--elf", type=Path, help="Resolve native allocation PCs with matching firmware ELF")
    args = parser.parse_args(argv)
    if args.profiles:
        for name, profile in PROFILES.items():
            target = SYSTEM_PROFILES.get(name)
            if target:
                print(f"{name:17} {target.machine}, {target.flash_mb} MiB flash: {target.description}")
            else:
                print(f"{name:17} {profile.machine}, {profile.flash_mb} MiB flash: {profile.description} (developer only)")
        return 0
    if args.port and args.profile:
        parser.error("--profile selects an emulator; --port selects a physical board.")
    if args.devices or args.port:
        try:
            import serial
        except ImportError:
            parser.error("Install arclet-studio-core[usb] for USB support.")
    if args.devices:
        for row in usb.listed():
            print(f"{row['port']}\t{row['name'] or 'not checked yet'}")
        return 0
    if args.install or args.games or args.remove:
        if not args.port or args.development or args.installed or bool(args.game) != args.install:
            parser.error("--install takes a game and --port; --games and --remove only --port.")
        return keep(args)
    system = not args.game and not args.installed
    if args.game and args.installed or args.port and (args.headless or system):
        parser.error("Specify a game or --installed ID; --headless applies only to the emulator.")
    if args.installed and any(c not in "abcdefghijklmnopqrstuvwxyz0123456789-_" for c in args.installed):
        parser.error("Invalid library ID.")
    path = args.game
    if args.development:
        if not path or not path.is_dir() or not args.port:
            parser.error("--development needs a game project and --port.")
        return development(path, args.port, args.service)
    if args.service:
        parser.error("--service requires --development.")
    if path and not path.is_dir() and not (path.is_file() and path.suffix == ".arc"):
        parser.error("Expected a game project directory or an .arc package.")
    if args.test_build and (not path or args.port):
        parser.error("--test-build requires a game and runs only in the Studio emulator.")
    name = args.profile or DEFAULT_PROFILE
    official = system and not args.local_firmware
    if official and name not in SYSTEM_PROFILES:
        parser.error("This profile is developer-only; use --local-firmware with a prebuilt image.")
    if args.local_firmware and not system:
        parser.error("--local-firmware selects the developer image only for a system launch.")
    profile = (SYSTEM_PROFILES if official else PROFILES)[name]
    kodeck = name == "kodeck-v05"
    if not kodeck and (args.sd_card is not None or args.battery is not None or args.mute):
        parser.error("--sd-card, --battery and --mute require --profile kodeck-v05.")
    if args.battery is not None and not 0 <= args.battery <= 100:
        parser.error("--battery must be between 0 and 100.")
    if args.test_build and args.sd_card is not None:
        parser.error("--test-build uses isolated storage and cannot attach an SD image.")
    from .devconsole import symbolizer
    with ExitStack() as stack:
        audio = None
        battery = args.battery if args.battery is not None else (80 if kodeck else None)
        if kodeck and not (args.headless or args.mute or args.test_build):
            from .system_window import build_panel
            playback, audio = platform_io.panel_pair()
            stack.enter_context(audio)
            with playback:
                stack.enter_context(subprocess.Popen([build_panel(), "--audio"], stdin=playback))
                # Close guest socket before Popen waits on early launch failures.
                stack.callback(audio.close)
        if system:
            monitor = None
            if not args.headless:
                host, monitor = platform_io.panel_pair()
                stack.enter_context(host)
                stack.enter_context(monitor)
            conn, proc = stack.enter_context(emulator(
                emulator_binary(profile, official=official), True, name, profile, monitor,
                sd_card=args.sd_card, battery=battery, audio=audio, official=official))
            ready = studio_reply(conn, proc, 90, terminal_log)
            if ready != b"ready " + profile.env.encode():
                raise ValueError(f"Unexpected Studio greeting: {ready!r}; do not overwrite existing flash. "
                                 "Check that it was created by this Studio target before migrating.")
            if monitor is not None:
                from .system_window import show_system
                return show_system(host, conn, proc, name)
            return play(Session(conn, proc, b"", name), None, name)
        request = NativeRequest(path, args.installed, args.profile, args.port,
                                args.test_build, args.headless, args.sd_card, args.battery)
        resolve = symbolizer(args.elf, parser) if args.elf else None
        with native_session(request, on_log=terminal_log, audio=audio) as session:
            return play(session, resolve, name if not args.port else None)


if __name__ == "__main__":
    try:
        sys.exit(main())
    except KeyboardInterrupt:
        sys.exit(130)
    except (OSError, ValueError, subprocess.CalledProcessError) as e:
        sys.exit(str(e))
