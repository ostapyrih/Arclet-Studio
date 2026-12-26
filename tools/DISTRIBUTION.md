# Portable builds

Portable Studio CI builds Core for Windows x64, Linux x64 and macOS arm64
and x64. It launches the embedded interpreter in isolated mode with an empty
PATH and checks the actual RPC handshake. The Windows preview bundles Desktop
and Core. CI artifacts are unsigned previews and expire. Never install them
through the updater.

## Signed updates

The repository owner completes [one-time setup](SIGNING.md) on a trusted PC.
Run Release on main with the exact Core version and publish enabled only
when approved. Once the tests pass, the Python package and each system build in
parallel, and each one signs its own manifest and publishes itself to vX.Y.Z as
soon as it is ready. Run Desktop release on main with a Core version that is
already out for all four systems; its systems publish to desktop-vX.Y.Z the same
way. When GitHub has no machine for a system, the Retry workflow starts it again up to
seven times. After another failure, or later, re-run the failed jobs, even days later: the others are already out, and Studio offers a version only on
the systems that have it. Bump desktop/pubspec.yaml before each new Desktop release.
Rewrite desktop/RELEASE_NOTES.md too.
Use a fresh release for any correction. The Ed25519 signatures authenticate
the update manifests. Windows Authenticode is separate.

People install `ArcletStudio-Setup-X.Y.Z.exe` or `arclet-studio_X.Y.Z_amd64.deb`.
On a Mac it is `ArcletStudio-X.Y.Z-arm64.dmg` or `-x64.dmg`.
`tools/make_installer.py` builds them from the same bundle as the archives. The
Windows installer adds the C++ compiler and zlib from MSYS2 with their licences
in `toolchain/`, installs for the current user without administrator rights and
replaces an older version in place. The `.deb` depends on `g++` and
`zlib1g-dev`. The workflow installs each one, creates and runs a game, and
uninstalls it before anything is published. The archives are only what the
in-app updater downloads.

A newer installer wins over older versions downloaded by the updater. The Windows
uninstaller removes those downloads and keeps projects, saves and SDKs.

The Mac app keeps Core and the updater in `Contents/Resources` and holds one processor.
It is signed without a certificate (ad hoc): Apple silicon needs a signature to start
a program, but this one names nobody, so Gatekeeper asks the person once. An update is
a whole new app in `~/.arclet/studio/installs`; the one in Applications never changes.
`tools/check_mac.sh` installs from the image, runs a game without the PATH of the
terminal and checks the signature again. A Developer ID with notarisation would remove the
question and keep folder permissions between updates.

The bootstrap carries the trusted public key. Unsigned previews require
manual replacement. Keep the original folder in place. Installed versions
are stored per base path in ~/.arclet/studio/installs. The updater checks
the manifest signature, platform, byte count and SHA-256 before extraction.
A successful Core handshake and Desktop activation commit the current pair.

## Offline candidate preparation

Use a trusted checkout at the exact build commit with Python 3.12 and
cryptography. Put the archive of one system in a clean directory: the
`core-<target>` archive from CI, or `desktop-<target>` together with its
installer. Use only artifacts from the same commit. Run these commands on the
signing machine with raw Ed25519 key files kept outside the repository and that
directory. Never ship a private key. The verifier needs a public key provisioned
independently of the download.

```sh
python tools/distribution.py stage dist/windows studio
python tools/distribution.py sign dist/windows/core-x86_64-pc-windows-msvc.json "$SIGNING_KEY_FILE"
python tools/distribution.py verify dist/windows/core-x86_64-pc-windows-msvc.json studio "$TRUSTED_PUBLIC_KEY_FILE" 0.2.23
```

The verifier checks file sizes and digests and does not extract anything. Only use
files listed in the verified manifest. These commands do not publish.

## Core 0.2.23 service acceptance

Check the SDK 0.2.11 payload and manager, CLI 0.2.15 wheel and Core 0.2.23
wheel against the trusted candidate manifests. Install the three wheels
in one clean environment. Extract the service check ZIP to another directory.
Run the following outside all checkouts. Substitute the absolute paths and
the SDK ZIP digest from the verified SDK manifest.

```sh
arclet sdk install 0.2.11 --archive /path/to/arclet-sdk-0.2.11.zip --archive-sha256 DIGEST
python /path/to/checks/services.py --via core
python /path/to/checks/services.py --via cli
```

Each command runs six SDK projects in Local mode with fresh session state.
Use `--service database` to run a single scenario. Other choices are
`storage`, `achievements`, `matchmaking`, `runtime` and `profile`. The two
WASM projects also require Node.js, clang++ with wasm32 support and wasm-ld.
A C++17 host compiler and zlib are required for host games. See the included
PROTOCOL.md for expected events. For a portable archive, extract it to a
clean folder and use its Python interpreter for the Core command.

The OS source export retains its SDK 0.2.0 baseline. The candidate records
the OS and Network revisions used for compatibility checks.
