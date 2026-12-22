"""Run only on the release runner. Signs release.json of the wheel or stages and signs one archive."""
import argparse
import base64
import os
from pathlib import Path

from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey
from distribution import sign, stage, verify


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("component", choices=["desktop", "studio"])
    parser.add_argument("version")
    parser.add_argument("folder", type=Path)
    args = parser.parse_args()
    secret = os.environ.pop("ARCLET_RELEASE_KEY", "")
    public = os.environ.pop("ARCLET_RELEASE_PUB", "")
    if not secret or not public:
        raise SystemExit("Missing signing configuration. Run tools/setup_signing.py on the owner's computer.")
    key = Ed25519PrivateKey.from_private_bytes(base64.b64decode(secret, validate=True))
    if key.public_key().public_bytes_raw() != base64.b64decode(public, validate=True):
        raise SystemExit("Signing key does not match the embedded trust anchor")
    manifest = args.folder / "release.json"
    if not manifest.exists():
        manifest = stage(args.folder, args.component)
    sign(manifest, key)
    verify(manifest, key.public_key(), args.component, args.version)


if __name__ == "__main__":
    main()
