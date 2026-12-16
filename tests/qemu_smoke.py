"""Exercise the native API against a real Espressif QEMU developer image."""
import argparse
from pathlib import Path
from time import monotonic

from arclet_studio import NativeRequest, native_session


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("package", type=Path, help="Trusted game .arc or project")
    parser.add_argument("--profile", default="h1")
    args = parser.parse_args()
    with native_session(NativeRequest(args.package, profile=args.profile, isolated=True),
                        on_log=print) as game:
        # Let the newly launched game enter its input loop.
        warmup = monotonic() + 1
        while monotonic() < warmup and game.exit_code is None:
            game.poll()
        game.send_input(b"Q")
        timeout = monotonic() + 20
        while game.exit_code is None and monotonic() < timeout:
            line = game.poll()
            if line.startswith("[studio]"):
                print(line)
        if game.exit_code != 0:
            raise SystemExit("The game did not return to HOME successfully")


if __name__ == "__main__":
    main()
