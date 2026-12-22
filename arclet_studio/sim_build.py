"""Host compiler worker, launched in an isolated process with the selected SDK."""
from concurrent.futures import ThreadPoolExecutor
import glob
import importlib.util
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

# By its path: this folder has modules named like those of the SDK.
_spec = importlib.util.spec_from_file_location("objects", os.path.join(ROOT, "objects.py"))
objects = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(objects)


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
    return os.path.join(folder, "manifest.o")


def main():
    game_dir, _, meta, game_id, kind, _, obj_dir, incs, sources = bg.prepare_project(sys.argv[2])
    if meta.get("kind", "game") != "game":
        raise ValueError("Build system applications in the Arclet OS workspace")
    # The engine does not see the files of the game, so one compiled engine serves every game.
    sdk_incs = [*incs[:2], "-I" + ROOT, "-I" + os.path.join(ROOT, "studio/simulator")]
    engine = sorted(glob.glob(os.path.join(ROOT, "engine", "*.cpp")))
    simulator = sorted(glob.glob(os.path.join(ROOT, "studio", "simulator", "*.cpp")))
    if bg.uses_3d(meta):  # a console loads the 3D driver next to the game; the simulator links it in
        sdk = Path(sys.argv[1])
        sdk_incs.insert(0, "-I" + str(sdk / "sdk/drivers/soft3d"))
        jet = sdk / "third_party/jet/src"
        engine += [str(jet / n) for n in ("Material.cpp", "Renderer.cpp", "Texture.cpp", "TrigLUT.cpp")]
        engine.append(str(sdk / "sdk/drivers/soft3d/driver.cpp"))

    flags = ["-O1", "-g", "-DARCLET_SIM=1", "-Wall", "-Wno-unused-function"]
    options = []  # what only the simulator itself asks about
    if resource := bg.resource_path(game_dir, meta):
        shutil.copyfile(resource, os.path.join(bg.BUILD, "resources.bin"))
        options.append("-DARCLET_SIM_RESOURCES=1")
    if "ram" in meta:
        options.append(f"-DARCLET_SIM_RAM_MIN={int(meta['ram'])}")
    if bg.uses_3d(meta):
        options.append("-DARCLET_SIM_R3D=1")
    if any("local" in meta.get(k, {}).get("features", []) for k in ("requires", "uses")):
        options.append('-DARCLET_LOCAL_GAME="' + game_id + '"')
    if meta.get("sessions") or meta.get("server") or any("match" in meta.get(k, {}).get("features", []) for k in ("requires", "uses")):
        flags.append("-DARCLET_SIM_MATCH")
        sdk_incs.append("-I" + os.path.join(ROOT, "os"))
        engine.append(os.path.join(ROOT, "os/kernel/loader/sha512.cpp"))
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
        options += ["-DARCLET_SIM_SDL=1"] + subprocess.check_output([sdl, "--cflags"], text=True).split()
        libs += subprocess.check_output([sdl, "--libs"], text=True).split()
    cache = objects.Cache(os.environ["ARCLET_OBJECTS"], bg.BUILD)

    def build(job):
        number, (src, extra) = job
        obj = os.path.join(obj_dir, f"{number:02d}_{os.path.basename(src)}.o")
        base = [cc, "-std=gnu11"] if src.endswith(".c") else [cxx, "-std=gnu++17"]
        return obj, *cache.compile([*base, *flags, *extra, "-c", src, "-o", obj])

    jobs = [*((s, ["-DARCLET_SIM_SCENE=1", *incs]) for s in sources), *((s, sdk_incs) for s in engine), *((s, options + sdk_incs) for s in simulator)]
    with ThreadPoolExecutor(os.cpu_count()) as pool:
        built = list(pool.map(build, enumerate(jobs)))
    for _, _, output in built:
        sys.stderr.write(output)
    sys.stderr.flush()
    if any(code for _, code, _ in built):
        sys.exit("sim_build: compilation failed")
    objects.trim(cache.folder)
    objs = [obj for obj, _, _ in built]
    if os.name == "nt":
        objs.append(utf8_manifest(obj_dir))
    out = os.path.join(bg.BUILD, "simulator.exe" if os.name == "nt" else "simulator")
    bg.run([cxx, *objs, *libs, "-o", out])
    print(f"sim_build: {out}{' (window + headless)' if '-DARCLET_SIM_SDL=1' in options else ' (headless only: SDL2 not found)'}")


if __name__ == "__main__":
    main()
