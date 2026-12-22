"""Compilers and the emulator that Studio installs and looks after, each in a folder of its own.

They are not part of the installer: most people need none or one of them, and together they take
more than a gigabyte. Nothing outside the Arclet folder changes. What the person already has is used first."""
import contextlib
import hashlib
from http.client import HTTPException
import json
import os
from pathlib import Path, PurePosixPath
import platform
import re
import shutil
import ssl
import subprocess
import tarfile
import tempfile
import time
from typing import NamedTuple
from urllib.parse import urlsplit
from urllib.request import Request, urlopen
import zipfile

import arclet_sdk as sdk
import certifi

from .platform_io import EXE, lock_flash


class Archive(NamedTuple):
    url: str
    sha256: str
    size: int


class Part(NamedTuple):
    program: str  # a pattern for the program that shows whether the part works
    keep: str  # which files of the archive are needed
    variable: str  # what tells a build or a run where the part is
    system: tuple  # the programs on PATH that do the same
    archives: dict
    folder: bool = False  # the variable names the folder of the program


class Tool(NamedTuple):
    version: str
    disk: int  # roughly, once installed
    parts: tuple


_QEMU = ("https://github.com/espressif/qemu/releases/download/esp-develop-9.2.2-20261109/"
         "qemu-xtensa-softmmu-esp_develop_9.2.2_20261109-")
_GCC = ("https://github.com/espressif/crosstool-NG/releases/download/esp-14.2.0_20241119/"
        "xtensa-esp-elf-14.2.0_20241119-")
_ZIG = "https://files.pythonhosted.org/packages/"
_NODE = "https://nodejs.org/dist/v26.15.1/node-v26.15.1-"
# Digests: the checksum file of the QEMU release, tools/tools.json of ESP-IDF v5.4.2, the package
# index of ziglang and SHASUMS256.txt of Node.js. A tool of another version is another folder.
TOOLS = {
    "emulator": Tool("9.2.2-20261109", 80 << 20, (
        Part("qemu/bin/qemu-system-xtensa", "", "ARCLET_QEMU", ("qemu-system-xtensa",), {
            ("Linux", "x86_64"): Archive(_QEMU + "x86_64-linux-gnu.tar.xz", "fbc3bffa9fa71192847969a627a584aabe2e86d85bed4902a096ff06c2b8a815", 16006136),
            ("Windows", "amd64"): Archive(_QEMU + "x86_64-w64-mingw32.tar.xz", "1ffa852b5f80ac6d51cdfac463658323c27a22b94c0d7e74b58065b00b2bf25f", 36362200),
            ("Darwin", "arm64"): Archive(_QEMU + "aarch64-apple-darwin.tar.xz", "35d0b68908c90697f997543e0c604d4462b46abff7c4bcb07ba513dcc300c792", 4309512),
            ("Darwin", "x86_64"): Archive(_QEMU + "x86_64-apple-darwin.tar.xz", "f0d0e055fb4e190cc2c652f0591f74ea00e543acd7b88cde7e34d24f51f87d11", 4484836),
        }),)),
    "device": Tool("14.2.0-20241119", 730 << 20, (
        # The second C library in the archive is a third of it, and games link none.
        Part("xtensa-esp-elf/bin/xtensa-esp32s3-elf-gcc", r"(?!xtensa-esp-elf/picolibc/)", "ARCLET_TOOLCHAIN",
             ("xtensa-esp32s3-elf-gcc", "xtensa-esp32-elf-gcc"), {
            ("Linux", "x86_64"): Archive(_GCC + "x86_64-linux-gnu.tar.xz", "e3e6dcf3d275c3c9ab0e4c8a9d93fd10e7efc035d435460576c9d95b4140c676", 174652716),
            ("Windows", "amd64"): Archive(_GCC + "x86_64-w64-mingw32.zip", "62ae704777d73c30689efff6e81178632a1ca44d1a2d60f4621eb997e040e028", 386316009),
            ("Darwin", "arm64"): Archive(_GCC + "aarch64-apple-darwin.tar.xz", "b9732bb3cdcd6a50420c25eb9a8d90eb1216a0a0a274c8ffd4c2037167b5081f", 167948176),
            ("Darwin", "x86_64"): Archive(_GCC + "x86_64-apple-darwin.tar.xz", "1ca7a93825d5b84f6547fa73e6174acadb9af5c877f365e50e176936784383ea", 182782108),
        }, folder=True),)),
    # clang and its WebAssembly linker in one program, and what runs the result.
    "server": Tool("zig-0.17.1-node-26.15.1", 360 << 20, (
        Part("ziglang/zig", r"ziglang/(zig(\.exe)?$|LICENSE|lib/include/|lib/std/std\.zig$)", "ARCLET_ZIG",
             ("clang++", "wasm-ld"), {
            ("Linux", "x86_64"): Archive(_ZIG + "59/e3/2a34676370a11c36b7cd04ffb2439c1089c0530cf4b01408c77cf7f8d9c3/ziglang-0.17.1-py3-none-manylinux_2_12_x86_64.manylinux2010_x86_64.musllinux_1_1_x86_64.whl", "ea6cc5d87b033cf0aedfbc8f9549a908cae6c50ac31f1698188fa48a74524b54", 101083562),
            ("Windows", "amd64"): Archive(_ZIG + "c8/6c/2013114fa780f0cf490cdc98bdd5bf7dce706a5dbd86e50ec4132cf7d4b1/ziglang-0.17.1-py3-none-win_amd64.whl", "69c3dfc3aff6a297ec4017aa904782c0e450eb988982d7f675d83edce27526fb", 101924940),
            ("Darwin", "arm64"): Archive(_ZIG + "ea/e1/4a9a97324fcf2d292c14a2e0121ea0df86c01d0c307ea24fa35aebaccd15/ziglang-0.17.1-py3-none-macosx_13_0_arm64.whl", "09953b6af7f64168b915180a42774f520f92d86ef6331b28e33915c7e1f0bb23", 100390379),
            ("Darwin", "x86_64"): Archive(_ZIG + "17/f6/f4dfc8cf0e510980fda251a8edf99823b9446f5d7a2a6a24801e55e09c28/ziglang-0.17.1-py3-none-macosx_13_0_x86_64.whl", "4e0b4b9c02b8d0d220e9948010f860b62ff11d96abb39762eca5fa2ef3f7bc97", 104485232),
        }),
        Part("node-*/node" if os.name == "nt" else "node-*/bin/node", r"node-[^/]+/(bin/node$|node\.exe$|LICENSE$)",
             "ARCLET_NODE", ("node",), {
            ("Linux", "x86_64"): Archive(_NODE + "linux-x64.tar.xz", "382e7f8a496c242fcfa2063d23d7904cb5b0629a6cb059e26548f047511e41ae", 34979808),
            ("Windows", "amd64"): Archive(_NODE + "win-x64.zip", "d2547f11d5f9b9d227c73ae32ce7c47ea9acfdf1fe77421268909c5e0c37de1e", 41382715),
            ("Darwin", "arm64"): Archive(_NODE + "darwin-arm64.tar.xz", "6c0bb15defe2f5ce840456c1fbb47a9e53a5783ae6a6da0014b73bb81f0d2d20", 30760312),
            ("Darwin", "x86_64"): Archive(_NODE + "darwin-x64.tar.xz", "ebe87985d5839d0a8e44eadaab59b7beb8c06e5f76edd492c3f00c4859311fc9", 32852404),
        }))),
}


def base():
    return sdk.home() / "studio/tools"


def folder(name):
    return base() / f"{name}-{TOOLS[name].version}"


def versions(name):
    """Every folder of this tool, also of the versions before."""
    return [path for path in base().glob(name + "-*") if path.is_dir()]


def program(path, part):
    return next(iter(path.glob(part.program + EXE)), None)


def installed(name):
    """The programs Studio has installed for this tool, by their variables, or None."""
    found = {part.variable: program(folder(name), part) for part in TOOLS[name].parts}
    return found if all(found.values()) else None


def own(value):
    return Path(value).is_relative_to(base())


def on_system(part, env=None):
    env = os.environ if env is None else env
    named = env.get(part.variable)
    if named and not own(named):
        return part.folder and Path(named).is_dir() or bool(shutil.which(named))
    return all(shutil.which(name, path=env.get("PATH")) for name in part.system)


def environment(env=None):
    """Points builds and runs at installed tools. What the person has set or installed wins."""
    env = os.environ if env is None else env
    for name, tool in TOOLS.items():
        found = installed(name)
        for part in tool.parts:
            if part.variable in env and own(env[part.variable]):
                del env[part.variable]
            if found and part.variable not in env and not on_system(part, env):
                path = found[part.variable]
                env[part.variable] = str(path.parent if part.folder else path)


def ready(name):
    return installed(name) is not None or all(on_system(part) for part in TOOLS[name].parts)


def archives(name):
    """What to download for this computer, or None when there is no build for it."""
    here = platform.system(), platform.machine().lower()
    found = [part.archives.get(here) for part in TOOLS[name].parts]
    return found if all(found) else None


def size(path):
    """What the folder takes on disk: one file under several names, as in a compiler, counts once."""
    found = [item.lstat() for item in path.rglob("*") if not item.is_dir()]
    return sum({(info.st_dev, info.st_ino): info.st_size for info in found}.values())


def state():
    rows = []
    for name, tool in TOOLS.items():
        sources, found = archives(name), versions(name)
        rows.append(dict(
            name=name, version=tool.version, ready=ready(name), installed=installed(name) is not None,
            # An older version is here and this Studio needs another one.
            outdated=bool(found) and installed(name) is None,
            bytes=sum(map(size, found)), disk=tool.disk, available=sources is not None,
            download=sum(source.size for source in sources) if sources else 0))
    return rows


@contextlib.contextmanager
def alone():
    """One window at a time changes the tools; leftovers of an interrupted change go first."""
    base().mkdir(parents=True, exist_ok=True)
    with (base() / "lock").open("a") as lock:
        try:
            lock_flash(lock)
        except BlockingIOError:
            raise ValueError("Another window is installing or removing a tool") from None
        for path in base().glob(".work-*"):
            shutil.rmtree(path, ignore_errors=True)
        yield


def _download(source, path):
    """Yields the bytes as they arrive; a broken connection goes on from where it stopped."""
    # A new Windows does not have every root certificate yet, and only its own programs fetch them.
    trust = ssl.create_default_context()
    trust.load_verify_locations(certifi.where())
    done, failures = 0, 0
    with path.open("wb") as out:
        while done < source.size:
            try:
                with urlopen(Request(source.url, headers={"Range": f"bytes={done}-"}), timeout=60, context=trust) as reply:
                    if done and reply.status != 206:
                        raise OSError("the server cannot continue a download")
                    while block := reply.read(1 << 18):
                        out.write(block)
                        done += len(block)
                        yield block
                if done < source.size:
                    raise OSError("the connection was closed early")
            except (OSError, HTTPException) as exc:
                if shutil.disk_usage(path.parent).free < 1 << 20:
                    raise
                failures += 1
                cause = getattr(exc, "reason", None) or exc
                if failures > 3 or isinstance(cause, ssl.SSLCertVerificationError):
                    raise ValueError(f"Could not download from {urlsplit(source.url).hostname}: {cause}") from None
                time.sleep(failures)


def _unpack(path, target, keep):
    wanted = re.compile(keep)
    if path.suffix in (".zip", ".whl"):
        with zipfile.ZipFile(path) as pack:
            names = [name for name in pack.namelist() if wanted.match(name)]
            for name in names:
                parts = PurePosixPath(name)
                if parts.is_absolute() or ".." in parts.parts or ":" in name or "\\" in name:
                    raise ValueError("The archive names a file outside its folder")
            pack.extractall(target, names)
    else:
        with tarfile.open(path) as pack:
            pack.extractall(target, [item for item in pack if wanted.match(item.name)], filter="data")


def _check(command):
    try:
        done = subprocess.run([command, "version" if command.stem == "zig" else "--version"],
                              capture_output=True, text=True, timeout=60)
    except OSError as exc:
        raise ValueError(f"The program does not start: {exc}") from None
    if done.returncode:
        # A loader names the library that is missing; the person can install that.
        raise ValueError("The program does not start: " + (done.stderr.strip()[-300:] or str(done.returncode)))


def install(name, progress=lambda done, total: None):
    """Downloads the pinned archives, checks them and only then puts the tool in place of an older one."""
    if name not in TOOLS:
        raise ValueError("Unknown tool")
    tool, sources = TOOLS[name], archives(name)
    if sources is None:
        raise ValueError(f"No ready build of this tool for {platform.system()} {platform.machine()}")
    with alone():
        if installed(name):
            return
        total = sum(source.size for source in sources)
        if shutil.disk_usage(base()).free < total + tool.disk:
            raise ValueError(f"Not enough free space: {(total + tool.disk) >> 20} MB is needed")
        with tempfile.TemporaryDirectory(prefix=".work-", dir=base()) as work:
            unpacked, done, told = Path(work) / "unpacked", 0, -1
            unpacked.mkdir()
            for source, part in zip(sources, tool.parts):
                saved, digest = Path(work) / source.url.rsplit("/", 1)[1], hashlib.sha256()
                for block in _download(source, saved):
                    digest.update(block)
                    done += len(block)
                    if (now := min(done * 100 // total, 100)) != told:
                        told = now
                        progress(min(done, total), total)
                if digest.hexdigest() != source.sha256:
                    raise ValueError("The downloaded file does not match its checksum. Nothing was installed")
                _unpack(saved, unpacked, part.keep)
                saved.unlink()
                command = program(unpacked, part)
                if command is None:
                    raise ValueError("The archive has no program for this computer")
                command.chmod(0o755)  # a wheel does not keep it
                _check(command)
            for path in versions(name):
                _discard(path)
            unpacked.replace(folder(name))


def _discard(path):
    # Moved first: a program in use keeps its folder whole on Windows, and nothing is half deleted.
    try:
        gone = path.replace(path.with_name(".work-" + path.name))
    except OSError:
        raise ValueError("This tool is in use. Stop the running game or console first") from None
    shutil.rmtree(gone, ignore_errors=True)


def remove(name):
    """Deletes what Studio installed, in every version. Tools of the system are never touched."""
    if name not in TOOLS:
        raise ValueError("Unknown tool")
    with alone():
        for path in versions(name):
            _discard(path)
