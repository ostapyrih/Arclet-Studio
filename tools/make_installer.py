"""Build the Windows installer, the Debian package or the Mac disk image from a finished Desktop bundle."""
import argparse
import ctypes
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tarfile
import tempfile
import time

ROOT = Path(__file__).resolve().parents[1]
FILES = ROOT / "desktop/installer"
PACKAGES = ["mingw-w64-ucrt-x86_64-gcc", "mingw-w64-ucrt-x86_64-zlib"]
MSYS = Path("C:/msys64/usr/bin")
TOOLS = "Інструменти"  # a Ukrainian name, so that the check covers one


def version():
    return re.search(r"^version: (\d+\.\d+\.\d+)\+", (ROOT / "desktop/pubspec.yaml").read_text(), re.M)[1]


MANIFEST = b"""<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<assembly xmlns="urn:schemas-microsoft-com:asm.v1" manifestVersion="1.0">
  <trustInfo xmlns="urn:schemas-microsoft-com:asm.v3"><security><requestedPrivileges>
    <requestedExecutionLevel level="asInvoker" uiAccess="false"/>
  </requestedPrivileges></security></trustInfo>
  <compatibility xmlns="urn:schemas-microsoft-com:compatibility.v1"><application>
    <supportedOS Id="{8e0f7a12-bfb3-4fe8-b9a5-48fd50a15a9a}"/>
  </application></compatibility>
  <application><windowsSettings>
    <activeCodePage xmlns="http://schemas.microsoft.com/SMI/2019/WindowsSettings">UTF-8</activeCodePage>
  </windowsSettings></application>
</assembly>
"""


def accept_unicode_paths(folder):
    """GCC takes UTF-8 paths, but binutils cannot open a folder outside the system language.

    Give every other program the same manifest setting as GCC."""
    api = ctypes.WinDLL("kernel32", use_last_error=True)
    api.BeginUpdateResourceW.restype = ctypes.c_void_p
    api.BeginUpdateResourceW.argtypes = [ctypes.c_wchar_p, ctypes.c_int]
    api.UpdateResourceW.argtypes = [ctypes.c_void_p, ctypes.c_void_p, ctypes.c_void_p, ctypes.c_ushort,
                                    ctypes.c_char_p, ctypes.c_uint32]
    api.EndUpdateResourceW.argtypes = [ctypes.c_void_p, ctypes.c_int]
    changed = []
    for program in sorted(folder.rglob("*.exe")):
        if b"activeCodePage" in program.read_bytes():
            continue
        handle = api.BeginUpdateResourceW(str(program), False)
        # Type 24 is a manifest, name 1 the one of a program; MSYS2 stores it with language 0.
        if (not handle or not api.UpdateResourceW(handle, 24, 1, 0, MANIFEST, len(MANIFEST))
                or not api.EndUpdateResourceW(handle, False)):
            raise ctypes.WinError(ctypes.get_last_error())
        changed.append(program.name)
    return sorted(set(changed))


def check_toolchain(folder):
    """Build and run a program with the compiler, sources and output in a folder with a Ukrainian name."""
    source = folder.parent / "Гра з пробілом"
    source.mkdir()
    (source / "main.cpp").write_text("#include <filesystem>\n#include <regex>\n#include <string>\n#include <zlib.h>\n"
                                     "int main() { return std::string(zlibVersion()).empty(); }\n")
    env = dict(os.environ, PATH=f"{folder / 'ucrt64/bin'};C:/Windows/System32", TEMP=str(source), TMP=str(source))
    subprocess.run([folder / "ucrt64/bin/g++.exe", "-std=gnu++17", "-O1", "-g", source / "main.cpp", "-lz",
                    "-o", source / "main.exe"], env=env, check=True)
    subprocess.run([source / "main.exe"], env=env, check=True)


def toolchain(work):
    """The C++ compiler and zlib that the game simulator needs, in a folder of their own."""
    env = dict(os.environ, PATH=f"{MSYS};{os.environ['PATH']}", MSYSTEM="MSYS")

    def msys(command):
        return subprocess.run([MSYS / "bash.exe", "-c", command], env=env, check=True,
                              capture_output=True, text=True).stdout

    root = msys(f"cygpath -u '{work}'").strip() + "/msys"
    msys(f"mkdir -p '{root}/var/lib/pacman' '{root}/var/cache/pacman/pkg' '{root}/tmp'")
    subprocess.run([MSYS / "bash.exe", "-c",
                    f"pacman -Sy --noconfirm --noprogressbar --root '{root}' "
                    f"--cachedir '{root}/var/cache/pacman/pkg' {' '.join(PACKAGES)}"], env=env, check=True)
    rows = [row.split() for row in msys(f"pacman -Q --root '{root}'").splitlines()]
    source = work / "msys/ucrt64"
    out = work / TOOLS
    out.mkdir()
    # Only C and C++ builds run here; documentation and link-time optimisation are not used.
    shutil.copytree(source, out / "ucrt64", ignore=shutil.ignore_patterns("lto1.exe"))
    for name in ("doc", "info", "man", "locale"):
        shutil.rmtree(out / "ucrt64/share" / name, ignore_errors=True)
    changed = accept_unicode_paths(out)
    print("UTF-8 paths:", *changed)
    check_toolchain(out)
    names = "".join(f"{name} {ver}\n  https://repo.msys2.org/mingw/sources/\n" for name, ver in rows)
    (out / "PACKAGES.txt").write_text(
        "Binary packages from MSYS2 (https://www.msys2.org). Documentation is left out. The only change is\n"
        "the manifest setting activeCodePage=UTF-8 (tools/make_installer.py) in: " + ", ".join(changed) + "\n"
        "Licences: ucrt64/share/licenses. Sources of each package: https://packages.msys2.org\n\n" + names)
    return out


def windows(bundle, out, tools):
    inno = Path(os.environ.get("ProgramFiles(x86)", "C:/Program Files (x86)")) / "Inno Setup 6/ISCC.exe"
    subprocess.run([inno, "/Qp", f"/DVersion={version()}", f"/DBundle={bundle}",
                    f"/DToolchain={tools}", f"/DOut={out}", FILES / "windows.iss"], check=True)


def debian(bundle, out):
    with tempfile.TemporaryDirectory() as work:
        root = Path(work) / "root"
        app = root / "opt/arclet-studio"
        shutil.copytree(bundle, app, symlinks=True)
        for source, target in (("arclet-studio.desktop", "usr/share/applications/arclet-studio.desktop"),
                               ("icon.png", "usr/share/icons/hicolor/256x256/apps/arclet-studio.png")):
            (root / target).parent.mkdir(parents=True)
            shutil.copy(FILES / source, root / target)
        # Ask the binaries which libraries and minimum versions they need.
        (Path(work) / "debian").mkdir()
        (Path(work) / "debian/control").write_text("Source: arclet-studio\n\nPackage: arclet-studio\nArchitecture: amd64\n")
        needs = subprocess.check_output(["dpkg-shlibdeps", "--warnings=0", "-O", f"-l{app / 'lib'}", "--ignore-missing-info",
                                         app / "arclet_studio_ui", *sorted((app / "lib").glob("*.so"))],
                                        cwd=work, text=True)
        libraries = re.search(r"^shlibs:Depends=(.+)$", needs, re.M)[1]
        size = sum(p.lstat().st_size for p in root.rglob("*") if not p.is_dir()) // 1024
        control = root / "DEBIAN"
        control.mkdir()
        (control / "control").write_text(
            f"Package: arclet-studio\nVersion: {version()}\nArchitecture: amd64\nSection: devel\nPriority: optional\n"
            f"Maintainer: Arclet <noreply@users.noreply.github.com>\nInstalled-Size: {size}\n"
            f"Depends: {libraries}, g++, zlib1g-dev, libsecret-tools\nHomepage: https://github.com/ostapyrih/Arclet-Studio\n"
            "Description: Create and run games for the Arclet console\n"
            " Projects, a fast game simulator with one or two players, local online\n"
            " services and SDK versions in one window.\n")
        subprocess.run(["chmod", "-R", "u+rwX,go+rX,go-w", root], check=True)
        subprocess.run(["dpkg-deb", "--root-owner-group", "-Zxz", "--build", root,
                        out / f"arclet-studio_{version()}_amd64.deb"], check=True)


FIRST = """Перетягни Arclet Studio до папки Applications і відкрий звідти.

Застосунок не має підпису Apple, тому macOS перший раз його зупинить. Дозволь один раз:
1. Відкрий Arclet Studio і закрий повідомлення macOS.
2. Системні параметри > Приватність і безпека > внизу «Все одно відкрити».
Оновлення зсередини Studio дозволу вже не потребують.


Drag Arclet Studio to the Applications folder and open it there.

The app has no Apple signature, so macOS stops it the first time. Allow it once:
1. Open Arclet Studio and close the message from macOS.
2. System Settings > Privacy & Security > "Open Anyway" at the bottom.
Updates from inside Studio do not need this again.
"""


def mac_app(built, app):
    """The app for this processor alone: Core inside it is, so the rest must not promise more."""
    subprocess.run(["ditto", "--arch", os.uname().machine, built, app], check=True)


def mac(app, out):
    """Apple silicon starts only signed programs. Without a certificate the signature names nobody."""
    subprocess.run(["codesign", "--force", "--deep", "--sign", "-", app], check=True)
    subprocess.run(["codesign", "--verify", "--deep", "--strict", app], check=True)
    sys.path.insert(0, str(ROOT / "tools"))
    from updater import target
    triple, _, cpu = target()
    with tarfile.open(out / f"desktop-{triple}.tar.gz", "w:gz") as archive:
        archive.add(app, app.name)
    with tempfile.TemporaryDirectory() as work:
        subprocess.run(["ditto", app, Path(work) / app.name], check=True)
        (Path(work) / "Applications").symlink_to("/Applications")
        (Path(work) / "Перший запуск — First launch.txt").write_text(FIRST, encoding="utf-8")
        image = out / f"ArcletStudio-{version()}-{cpu}.dmg"
        for attempt in range(5):  # Spotlight may still be reading the volume
            done = subprocess.run(["hdiutil", "create", "-volname", "Arclet Studio", "-srcfolder", work,
                                   "-fs", "HFS+", "-format", "UDZO", "-ov", image])
            if done.returncode == 0:
                return
            time.sleep(5)
        done.check_returncode()


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="action", required=True)
    command = commands.add_parser("toolchain", help="Windows: download and check the bundled compiler")
    command.add_argument("work", type=Path, help="A new folder")
    command = commands.add_parser("windows")
    command.add_argument("bundle", type=Path)
    command.add_argument("out", type=Path)
    command.add_argument("work", type=Path, help="The folder given to the toolchain command")
    command = commands.add_parser("debian")
    command.add_argument("bundle", type=Path)
    command.add_argument("out", type=Path)
    command = commands.add_parser("mac-app", help="Take the app Flutter built, for this processor")
    command.add_argument("built", type=Path)
    command.add_argument("app", type=Path)
    command = commands.add_parser("mac", help="Sign the app and pack it")
    command.add_argument("bundle", type=Path)
    command.add_argument("out", type=Path)
    args = parser.parse_args()
    if args.action == "mac-app":
        mac_app(args.built, args.app)
    elif args.action == "toolchain":
        args.work.mkdir(parents=True)
        toolchain(args.work.resolve())
    else:
        args.out.mkdir(parents=True, exist_ok=True)
        if args.action == "windows":
            windows(args.bundle.resolve(), args.out.resolve(), args.work.resolve() / TOOLS)
        elif args.action == "mac":
            mac(args.bundle.resolve(), args.out.resolve())
        else:
            debian(args.bundle.resolve(), args.out.resolve())
