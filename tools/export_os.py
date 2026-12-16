"""Export only the shared host primitives consumed by Arclet OS tooling."""
import argparse
from pathlib import Path
import tomllib
from zipfile import ZIP_STORED, ZipFile, ZipInfo

OS_FILES = (
    "LICENSE",
    "LICENSING.md",
    "arclet_studio/cloud.py",
    "arclet_studio/panel.cpp",
    "arclet_studio/studio/simulator/image_out.cpp",
    "arclet_studio/studio/simulator/image_out.h",
    "arclet_studio/studio/simulator/link.h",
)


def export(root, output):
    root, output = Path(root).resolve(), Path(output).resolve()
    version = tomllib.loads((root / "pyproject.toml").read_text())["project"]["version"]
    output.mkdir(parents=True, exist_ok=True)
    archive = output / f"arclet-studio-os-{version}.zip"
    with ZipFile(archive, "w") as z:
        for path in sorted(OS_FILES):
            member = ZipInfo(path)
            member.create_system = 3
            member.external_attr = 0o100644 << 16
            z.writestr(member, (root / path).read_bytes(), compress_type=ZIP_STORED)
    return archive


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path)
    parser.add_argument("--out", type=Path, default=Path("dist"))
    args = parser.parse_args()
    print(export(args.source, args.out))
