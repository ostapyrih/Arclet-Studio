"""Check the Desktop requirements against actual stdio RPC of each given Core tree."""
import json
from pathlib import Path
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
spec = json.loads((ROOT / "desktop/compatibility.json").read_bytes())


def check(info):
    return (info["protocol"] in spec["protocols"] and info["media"] == spec["media"]
            and set(spec["methods"]) <= set(info["methods"]))


for tree in [ROOT, *(Path(p).resolve() for p in sys.argv[1:])]:
    if not (tree / "arclet_studio/core.py").is_file():
        raise ValueError(f"Missing Core checkout: {tree}")
    result = subprocess.run(
        [sys.executable, "-c", "import arclet_studio; raise SystemExit(arclet_studio.main())",
         "serve", "--stdio"], cwd=tree, input=b'{"jsonrpc":"2.0","id":1,"method":"core.info"}\n',
        stdout=subprocess.PIPE, timeout=30, check=True)
    info = json.loads(result.stdout)["result"]
    if not check(info) or check(dict(info, protocol="0.0")) or check(dict(info, methods=[])):
        raise ValueError(f"Compatibility regression: {tree}")
    print(tree, info.get("version", "pre-version handshake"), info["protocol"], info["media"])
