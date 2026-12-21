"""Host compiler worker, launched in an isolated process with the selected SDK."""
import glob
import json
import os
from pathlib import Path
import shutil
import struct
import subprocess
import sys

ROOT = str(Path(__file__).resolve().parent)
sys.path.insert(0, str(Path(sys.argv[1]) / "sdk/tools"))
import build_game as bg


def utf8_manifest(folder):
    """An object that makes Windows pass UTF-8 paths to the game process, whatever the system language."""
    text = (b'<assembly xmlns="urn:schemas-microsoft-com:asm.v1" manifestVersion="1.0"><application><windowsSettings>'
            b'<activeCodePage xmlns="http://schemas.microsoft.com/SMI/2019/WindowsSettings">UTF-8</activeCodePage>'
            b"</windowsSettings></application></assembly>")
    text += b" " * (-len(text) % 4)

    def entry(kind, name, data, flags=0, language=0):
        return struct.pack("<IIHHHHIHHII", len(data), 32, 0xffff, kind, 0xffff, name, 0, flags, language, 0, 0) + data

    # A ready .res file: compiling a script would start the preprocessor, which fails on paths with spaces.
    (Path(folder) / "manifest.res").write_bytes(entry(0, 0, b"") + entry(24, 1, text, 0x1030, 0x409))
    bg.run(["windres", "-J", "res", "-O", "coff", "-i", "manifest.res", "-o", "manifest.o"], cwd=folder)
    return "manifest.o"


def main():
    game_dir, _, meta, game_id, kind, _, obj_dir, incs, sources = bg.prepare_project(sys.argv[2])
    if meta.get("kind", "game") != "game":
        raise ValueError("Build system applications in the Arclet OS workspace")
    incs += ["-I" + ROOT, "-I" + os.path.join(ROOT, "studio/simulator")]
    sources += sorted(glob.glob(os.path.join(ROOT, "engine", "*.cpp")))
    if bg.uses_3d(meta):  # a console loads the 3D driver next to the game; the simulator links it in
        sdk = Path(sys.argv[1])
        incs.insert(0, "-I" + str(sdk / "sdk/drivers/soft3d"))
        jet = sdk / "third_party/jet/src"
        sources += [str(jet / n) for n in ("Material.cpp", "Renderer.cpp", "Texture.cpp", "TrigLUT.cpp")]
        sources.append(str(sdk / "sdk/drivers/soft3d/driver.cpp"))
    sources += sorted(glob.glob(os.path.join(ROOT, "studio", "simulator", "*.cpp")))

    flags = ["-O1", "-g", "-DARCLET_SIM=1", "-Wall", "-Wno-unused-function"]
    if resource := bg.resource_path(game_dir, meta):
        bundled = os.path.join(obj_dir, "resources.bin")
        shutil.copyfile(resource, bundled)
        flags.append("-DARCLET_SIM_RESOURCES=" + json.dumps(bundled))
    if "ram" in meta:
        flags.append(f"-DARCLET_SIM_RAM_MIN={int(meta['ram'])}")
    if bg.uses_3d(meta):
        flags.append("-DARCLET_SIM_R3D=1")
    if any("local" in meta.get(k, {}).get("features", []) for k in ("requires", "uses")):
        flags.append('-DARCLET_LOCAL_GAME="' + game_id + '"')
    if meta.get("sessions") or meta.get("server") or any("match" in meta.get(k, {}).get("features", []) for k in ("requires", "uses")):
        flags.append("-DARCLET_SIM_MATCH")
        incs.append("-I" + os.path.join(ROOT, "os"))
        sources.append(os.path.join(ROOT, "os/kernel/loader/sha512.cpp"))
    # Returning a local's address is a hard error; clang (macOS) and GCC (Linux) name it differently.
    cxx = os.environ.get("CXX") or ("g++" if os.name == "nt" else "c++")
    cc = os.environ.get("CC") or ("gcc" if os.name == "nt" else "cc")
    is_clang = "clang" in subprocess.check_output([cxx, "--version"], text=True).lower()
    flags.append("-Werror=return-stack-address" if is_clang else "-Werror=return-local-addr")
    if kind == "arduboy":  # upstream sketches: their style warnings are not ours to fix
        flags += ["-Wno-deprecated-declarations", "-Wno-unknown-warning-option", "-Wno-unary-op-written-as-compound-assignment"]
    libs = ["-lz"]
    sdl = shutil.which("sdl2-config") or next(
        (p for p in (os.path.expanduser("~/.local/bin/sdl2-config"), "/opt/homebrew/bin/sdl2-config",
                     "/usr/local/bin/sdl2-config") if os.path.exists(p)), None)
    if os.name == "nt":
        libs += ["-lws2_32"]
        sdl = None  # sdl2-config is a POSIX shell script
    if sdl:
        flags += ["-DARCLET_SIM_SDL=1"] + subprocess.check_output([sdl, "--cflags"], text=True).split()
        libs += subprocess.check_output([sdl, "--libs"], text=True).split()
    # The GNU assembler and linker on Windows cannot open every Unicode path, so
    # they work in the build folder and see only plain relative names.
    here = dict(cwd=obj_dir, env=dict(os.environ, TMPDIR=".", TMP=".", TEMP="."))
    objs = []
    for i, src in enumerate(sources):
        obj = f"{i:02d}_{os.path.basename(src)}.o"
        is_c = src.endswith(".c")
        cmd = [cc, "-std=gnu11"] if is_c else [cxx, "-std=gnu++17"]
        bg.run(cmd + flags + incs + ["-c", os.path.abspath(src), "-o", obj], **here)
        objs.append(obj)
    if os.name == "nt":
        objs.append(utf8_manifest(obj_dir))
    out = os.path.join(bg.BUILD, "simulator.exe" if os.name == "nt" else "simulator")
    bg.run([cxx, *objs, *libs, "-o", os.path.relpath(out, obj_dir)], **here)
    print(f"sim_build: {out}{' (window + headless)' if '-DARCLET_SIM_SDL=1' in flags else ' (headless only: SDL2 not found)'}")


if __name__ == "__main__":
    main()
