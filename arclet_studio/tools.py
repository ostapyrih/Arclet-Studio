"""Compilers and the emulator that Studio installs for a person, each in a folder of its own.

Nothing outside the Arclet folder changes, and what the person already has on PATH is used first."""
import hashlib
import os
from pathlib import Path, PurePosixPath
import platform
import shutil
import subprocess
import tarfile
import tempfile
from typing import NamedTuple
from urllib.request import urlopen
import zipfile

import arclet_sdk as sdk

from .platform_io import EXE


class Archive(NamedTuple):
    url: str
    sha256: str
    size: int


class Tool(NamedTuple):
    version: str
    binary: str  # the program that shows whether it is ready
    folder: str  # where the programs are inside the archive
    variable: str  # what tells the build or the emulator where they are
    archives: dict


_QEMU = ("https://github.com/espressif/qemu/releases/download/esp-develop-9.2.2-20261109/"
         "qemu-xtensa-softmmu-esp_develop_9.2.2_20261109-")
_GCC = ("https://github.com/espressif/crosstool-NG/releases/download/esp-14.2.0_20241119/"
        "xtensa-esp-elf-14.2.0_20241119-")
# Digests: the checksum file of the QEMU release, and tools/tools.json of ESP-IDF v5.4.2.
TOOLS = {
    "emulator": Tool("9.2.2-20261109", "qemu-system-xtensa", "qemu/bin", "ARCLET_QEMU", {
        ("Linux", "x86_64"): Archive(_QEMU + "x86_64-linux-gnu.tar.xz", "fbc3bffa9fa71192847969a627a584aabe2e86d85bed4902a096ff06c2b8a815", 16006136),
        ("Windows", "amd64"): Archive(_QEMU + "x86_64-w64-mingw32.tar.xz", "1ffa852b5f80ac6d51cdfac463658323c27a22b94c0d7e74b58065b00b2bf25f", 36362200),
        ("Darwin", "arm64"): Archive(_QEMU + "aarch64-apple-darwin.tar.xz", "35d0b68908c90697f997543e0c604d4462b46abff7c4bcb07ba513dcc300c792", 4309512),
        ("Darwin", "x86_64"): Archive(_QEMU + "x86_64-apple-darwin.tar.xz", "f0d0e055fb4e190cc2c652f0591f74ea00e543acd7b88cde7e34d24f51f87d11", 4484836),
    }),
    "device": Tool("14.2.0-20241119", "xtensa-esp32s3-elf-gcc", "xtensa-esp-elf/bin", "ARCLET_TOOLCHAIN", {
        ("Linux", "x86_64"): Archive(_GCC + "x86_64-linux-gnu.tar.xz", "e3e6dcf3d275c3c9ab0e4c8a9d93fd10e7efc035d435460576c9d95b4140c676", 174700000),
        ("Windows", "amd64"): Archive(_GCC + "x86_64-w64-mingw32.zip", "62ae704777d73c30689efff6e81178632a1ca44d1a2d60f4621eb997e040e028", 386300000),
        ("Darwin", "arm64"): Archive(_GCC + "aarch64-apple-darwin.tar.xz", "b9732bb3cdcd6a50420c25eb9a8d90eb1216a0a0a274c8ffd4c2037167b5081f", 167900000),
        ("Darwin", "x86_64"): Archive(_GCC + "x86_64-apple-darwin.tar.xz", "1ca7a93825d5b84f6547fa73e6174acadb9af5c877f365e50e176936784383ea", 182800000),
    }),
}


def folder(name):
    return sdk.home() / "studio/tools" / f"{name}-{TOOLS[name].version}"


def installed(name):
    """The folder with the programs of a tool Studio has installed, or None."""
    tool = TOOLS[name]
    path = folder(name) / tool.folder
    return path if (path / (tool.binary + EXE)).is_file() else None


def environment(env=None):
    """Points builds and the emulator at installed tools. A variable the person has set wins."""
    env = os.environ if env is None else env
    for name, tool in TOOLS.items():
        path = installed(name)
        if path and tool.variable not in env and not shutil.which(tool.binary, path=env.get("PATH")):
            env[tool.variable] = str(path if name == "device" else path / (tool.binary + EXE))


def ready(name):
    tool = TOOLS[name]
    named = os.environ.get(tool.variable)
    if named:
        path = Path(named)
        return bool(shutil.which(named) if name == "emulator" else (path / (tool.binary + EXE)).is_file())
    return bool(shutil.which(tool.binary) or installed(name))


def archive(name):
    return TOOLS[name].archives.get((platform.system(), platform.machine().lower()))


def state():
    rows = []
    for name, tool in TOOLS.items():
        source = archive(name)
        rows.append(dict(name=name, version=tool.version, ready=ready(name), available=source is not None,
                         download=source.size if source else 0))
    return rows


def _unpack(path, target):
    if path.suffix == ".zip":
        with zipfile.ZipFile(path) as pack:
            for item in pack.infolist():
                name = PurePosixPath(item.filename)
                if name.is_absolute() or ".." in name.parts or ":" in item.filename or "\\" in item.filename:
                    raise ValueError("The archive names a file outside its folder")
            pack.extractall(target)
    else:
        with tarfile.open(path) as pack:
            pack.extractall(target, filter="data")


def install(name, progress=lambda done, total: None):
    """Downloads a pinned archive, checks it and only then puts it in place."""
    if name not in TOOLS:
        raise ValueError("Unknown tool")
    source, tool = archive(name), TOOLS[name]
    if source is None:
        raise ValueError(f"No ready build of this tool for {platform.system()} {platform.machine()}")
    if installed(name):
        return
    target = folder(name)
    target.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix=".install-", dir=target.parent) as work:
        saved = Path(work) / source.url.rsplit("/", 1)[1]
        digest, done, told = hashlib.sha256(), 0, -1
        with urlopen(source.url, timeout=60) as reply, saved.open("wb") as out:
            total = int(reply.headers.get("Content-Length") or source.size)
            while block := reply.read(1 << 18):
                out.write(block)
                digest.update(block)
                done += len(block)
                if done * 100 // total != told:
                    told = done * 100 // total
                    progress(done, total)
        if digest.hexdigest() != source.sha256:
            raise ValueError("The downloaded file does not match its checksum. Nothing was installed")
        unpacked = Path(work) / "unpacked"
        unpacked.mkdir()
        _unpack(saved, unpacked)
        program = unpacked / tool.folder / (tool.binary + EXE)
        try:
            check = subprocess.run([program, "--version"], capture_output=True, text=True, timeout=60)
        except OSError as exc:
            raise ValueError(f"The program does not start: {exc}") from None
        if check.returncode:
            # A loader names the library that is missing; the person can install that.
            raise ValueError("The program does not start: " + (check.stderr.strip()[-300:] or str(check.returncode)))
        if target.exists():  # an earlier attempt without its program
            shutil.rmtree(target)
        unpacked.replace(target)
