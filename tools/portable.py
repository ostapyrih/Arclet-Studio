"""Build and smoke-test a relocatable Core on its target OS (Python 3.12+)."""
import hashlib
import json
import os
from pathlib import Path
import platform
import shutil
import subprocess
import sys
import tarfile
import tempfile
import tomllib
import urllib.request

ROOT = Path(__file__).resolve().parents[1]
DIGESTS = {
    "x86_64-pc-windows-msvc": "51ce1061f62891598a63d3adefd55d4e6381ac82f2d2dbc7fe352511789831da",
    "x86_64-unknown-linux-gnu": "482ab7e324d42b0701f9ae88a8a86e9591b84a9a89d69e91d760796474609aad",
    "aarch64-apple-darwin": "608715a9847420a9928bdf8d2fb8138b85fdd688880a5f957c25513160597255",
    "x86_64-apple-darwin": "c6383b7e07bfda82bde259e716b1a66b57e794601bc883c4a60a14d5685fa995",
}
PYTHON = "python/python.exe" if os.name == "nt" else "python/bin/python3"


def target():
    cpu = platform.machine().lower()
    cpu = {"amd64": "x86_64", "arm64": "aarch64"}.get(cpu, cpu)
    return cpu + {"win32": "-pc-windows-msvc", "linux": "-unknown-linux-gnu",
                  "darwin": "-apple-darwin"}[sys.platform]


def smoke(bundle):
    with tempfile.TemporaryDirectory() as cwd:
        result = subprocess.run(
            [bundle.resolve() / PYTHON, "-IB", "-m", "arclet_studio", "serve", "--stdio"],
            input=b'{"jsonrpc":"2.0","id":1,"method":"core.info"}\n'
                  b'{"jsonrpc":"2.0","id":2,"method":"account.state"}\n', cwd=cwd,
            env=dict(os.environ, PATH="", ARCLET_HOME=cwd), stdout=subprocess.PIPE,
            timeout=30, check=True)
    info, account = (json.loads(line)["result"] for line in result.stdout.splitlines())
    spec = json.loads((ROOT / "desktop/compatibility.json").read_bytes())
    version = tomllib.loads((ROOT / "pyproject.toml").read_text())["project"]["version"]
    if (info["version"] != version or info["protocol"] not in spec["protocols"]
            or info["media"] != spec["media"] or not set(spec["methods"]) <= set(info["methods"])
            or not info["usb"] or "Install Arclet CLI" in account.get("unavailable", "")):
        raise RuntimeError(f"Incompatible portable build: {info} {account}")
    # An agent starts the MCP server through the launcher that Desktop keeps up to date.
    with tempfile.TemporaryDirectory() as cwd:
        env = dict(os.environ, PATH="", ARCLET_HOME=cwd)
        python = str(bundle.resolve() / PYTHON)
        request = dict(jsonrpc="2.0", id=1, method="agent.connect", params=dict(python=python))
        subprocess.run([python, "-IB", "-m", "arclet_studio", "serve", "--stdio"], cwd=cwd, env=env, timeout=30,
                       input=json.dumps(request).encode() + b"\n", stdout=subprocess.DEVNULL, check=True)
        (Path(cwd) / "game.json").write_text("{}")
        hello = subprocess.run([python, "-I", Path(cwd) / "studio/mcp.py", cwd], env=env, timeout=30, check=True,
                               input=b'{"jsonrpc":"2.0","id":1,"method":"initialize"}\n', stdout=subprocess.PIPE)
    if json.loads(hello.stdout)["result"]["serverInfo"]["version"] != version:
        raise RuntimeError("The MCP server did not start")
    print(target(), info)


def build(sdk, cli):
    triple = target()
    digest = DIGESTS[triple]
    url = ("https://github.com/astral-sh/python-build-standalone/releases/download/"
           f"20261215/cpython-3.12.16%2B20261215-{triple}-install_only_stripped.tar.gz")
    dist = ROOT / "dist"
    dist.mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(dir=dist) as temp:
        archive = Path(temp) / "runtime.tar.gz"
        with urllib.request.urlopen(url, timeout=120) as response, archive.open("wb") as stream:
            shutil.copyfileobj(response, stream)
        with archive.open("rb") as stream:
            if hashlib.file_digest(stream, "sha256").hexdigest() != digest:
                raise ValueError("Unexpected Python archive")
        bundle = Path(temp) / "portable core"
        with tarfile.open(archive) as source:
            source.extractall(bundle, filter="data")
        subprocess.run([bundle / PYTHON, "-I", "-m", "pip", "install", "--no-compile",
                        str(sdk.resolve()), str(cli.resolve()), ".[usb]"], cwd=ROOT, check=True)
        for license_file in ROOT.glob("LICENSE*"):
            shutil.copy2(license_file, bundle)
        bundle.rename(dist / "core")
    smoke(dist / "core")
    archive = shutil.make_archive(str(dist / ("core-" + triple)), "zip" if os.name == "nt" else "gztar",
                                  dist, "core")
    with tempfile.TemporaryDirectory() as checkout:
        if os.name == "nt":
            shutil.unpack_archive(archive, checkout)
        else:
            shutil.unpack_archive(archive, checkout, filter="data")
        smoke(Path(checkout) / "core")


if __name__ == "__main__":
    build(Path(sys.argv[1]), Path(sys.argv[2]))
