"""Build the Windows installer or the Debian package from a finished Desktop bundle."""
import argparse
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]
FILES = ROOT / "desktop/installer"
PACKAGES = ["mingw-w64-ucrt-x86_64-gcc", "mingw-w64-ucrt-x86_64-zlib"]
MSYS = Path("C:/msys64/usr/bin")


def version():
    return re.search(r"^version: (\d+\.\d+\.\d+)\+", (ROOT / "desktop/pubspec.yaml").read_text(), re.M)[1]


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
    out = work / "toolchain"
    out.mkdir()
    # Only C and C++ builds run here; documentation and link-time optimisation are not used.
    shutil.copytree(source, out / "ucrt64", ignore=shutil.ignore_patterns("doc", "info", "man", "locale", "lto1.exe"))
    names = "".join(f"{name} {ver}\n  https://repo.msys2.org/mingw/sources/\n" for name, ver in rows)
    (out / "PACKAGES.txt").write_text(
        "Unmodified binary packages from MSYS2 (https://www.msys2.org).\n"
        "Licences: ucrt64/share/licenses. Sources of each package: https://packages.msys2.org\n\n" + names)
    return out


def windows(bundle, out):
    inno = Path(os.environ.get("ProgramFiles(x86)", "C:/Program Files (x86)")) / "Inno Setup 6/ISCC.exe"
    with tempfile.TemporaryDirectory(ignore_cleanup_errors=True) as work:
        tools = toolchain(Path(work).resolve())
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
            f"Depends: {libraries}, g++, zlib1g-dev\nHomepage: https://github.com/ostapyrih/Arclet-Studio\n"
            "Description: Create and run games for the Arclet console\n"
            " Projects, a fast game simulator with one or two players, local online\n"
            " services and SDK versions in one window.\n")
        subprocess.run(["chmod", "-R", "u+rwX,go+rX,go-w", root], check=True)
        subprocess.run(["dpkg-deb", "--root-owner-group", "-Zxz", "--build", root,
                        out / f"arclet-studio_{version()}_amd64.deb"], check=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("bundle", type=Path)
    parser.add_argument("out", type=Path)
    args = parser.parse_args()
    args.out.mkdir(parents=True, exist_ok=True)
    (windows if sys.platform == "win32" else debian)(args.bundle.resolve(), args.out.resolve())
