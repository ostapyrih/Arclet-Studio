"""Install the ESP-IDF 5.4.2 Xtensa toolchain in the disposable CI runner."""
import hashlib
import os
from pathlib import Path
import platform
import shutil
import subprocess
import urllib.request

# Archive digests from espressif/esp-idf v5.4.2 tools/tools.json.
targets = {
    ("Linux", "x86_64"): ("x86_64-linux-gnu.tar.xz", "e3e6dcf3d275c3c9ab0e4c8a9d93fd10e7efc035d435460576c9d95b4140c676"),
    ("Darwin", "arm64"): ("aarch64-apple-darwin.tar.xz", "b9732bb3cdcd6a50420c25eb9a8d90eb1216a0a0a274c8ffd4c2037167b5081f"),
    ("Darwin", "x86_64"): ("x86_64-apple-darwin.tar.xz", "1ca7a93825d5b84f6547fa73e6174acadb9af5c877f365e50e176936784383ea"),
    ("Windows", "amd64"): ("x86_64-w64-mingw32.zip", "62ae704777d73c30689efff6e81178632a1ca44d1a2d60f4621eb997e040e028"),
}


def main():
    root = Path(os.environ["RUNNER_TEMP"])
    suffix, digest = targets[platform.system(), platform.machine().lower()]
    version = "14.2.0_20241119"
    archive = root / f"xtensa-esp-elf-{version}-{suffix}"
    url = f"https://github.com/espressif/crosstool-NG/releases/download/esp-{version}/{archive.name}"
    with urllib.request.urlopen(url, timeout=120) as response, archive.open("wb") as out:
        shutil.copyfileobj(response, out)
    with archive.open("rb") as source:
        if hashlib.file_digest(source, "sha256").hexdigest() != digest:
            raise ValueError("Incorrect toolchain archive")
    subprocess.run(["tar", "-xf", archive.name], cwd=root, check=True)
    with open(os.environ["GITHUB_ENV"], "a", encoding="utf-8") as env:
        print("ARCLET_TOOLCHAIN=" + str(root / "xtensa-esp-elf/bin"), file=env)


if __name__ == "__main__":
    main()
