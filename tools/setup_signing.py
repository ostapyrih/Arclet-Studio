"""One-time owner setup. Never pass the signing secret in command arguments."""
import base64
import getpass
import hashlib
import os
from pathlib import Path
import subprocess
import sys

from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey

REPO = "ostapyrih/Arclet-Studio"
SECRET = "ARCLET_RELEASE_KEY"
PUBLIC = "ARCLET_RELEASE_PUB"


def gh(*args, data=None):
    command = ["gh", *args]
    if args[0] != "api":
        command.extend(["-R", REPO])
    env = dict(os.environ, GH_HOST="github.com", GH_PROMPT_DISABLED="1")
    env.pop("GH_DEBUG", None)
    return subprocess.run(command, input=data, capture_output=True, env=env, check=True).stdout


def setup(folder):
    # List metadata first. A denied read must never trigger key replacement.
    root = f"repos/{REPO}/actions"
    names = gh("api", root + "/secrets", "--paginate", "--jq", ".secrets[].name").decode().splitlines()
    values = gh("api", root + "/variables", "--paginate", "--jq",
                f'.variables[] | select(.name == "{PUBLIC}") | .value').decode().splitlines()
    published = values[0] if values else None
    if SECRET in names:
        if not published:
            raise ValueError("Existing signing secret without public key. Restore the original public key.")
        raise ValueError("Signing is already configured. Existing keys were not changed.")
    folder.mkdir(mode=0o700, parents=True, exist_ok=True)
    backup = folder / "studio-release.pem"
    if published and not backup.exists():
        raise ValueError("An existing public key is registered. Restore the matching encrypted backup first.")
    if backup.exists():
        password = getpass.getpass("Backup passphrase: ").encode()
        key = serialization.load_pem_private_key(backup.read_bytes(), password)
        if not isinstance(key, Ed25519PrivateKey):
            raise ValueError("Expected an Ed25519 backup")
    else:
        password = getpass.getpass("New backup passphrase: ").encode()
        if not password or password != getpass.getpass("Repeat passphrase: ").encode():
            raise ValueError("Empty or mismatched passphrase")
        key = Ed25519PrivateKey.generate()
        encrypted = key.private_bytes(serialization.Encoding.PEM, serialization.PrivateFormat.PKCS8,
                                      serialization.BestAvailableEncryption(password))
        with os.fdopen(os.open(backup, os.O_CREAT | os.O_EXCL | os.O_WRONLY, 0o600), "wb") as file:
            file.write(encrypted)
            file.flush()
            os.fsync(file.fileno())
        key = serialization.load_pem_private_key(backup.read_bytes(), password)
    public = key.public_key().public_bytes_raw()
    encoded = base64.b64encode(public).decode()
    if published is not None and published != encoded:
        raise ValueError("The backup does not match the existing public key")
    if published is None:
        gh("variable", "set", PUBLIC, "--body", encoded)
    gh("secret", "set", SECRET, data=base64.b64encode(key.private_bytes_raw()))
    print("Repository", REPO)
    print("Encrypted backup", backup)
    print("Public key SHA-256", hashlib.sha256(public).hexdigest())


if __name__ == "__main__":
    try:
        if not sys.stdin.isatty():
            raise ValueError("Run from an interactive terminal on your own computer")
        setup(Path.home() / ".arclet" / "signing")
    except subprocess.CalledProcessError:
        sys.exit("GitHub CLI failed. Check gh auth status and repository administrator permissions. "
                 "Retry with the same backup. ")
    except (OSError, ValueError) as exc:
        sys.exit(str(exc))
