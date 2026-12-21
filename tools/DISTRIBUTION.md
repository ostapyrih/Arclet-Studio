# Portable builds

Portable Studio CI builds Core for Windows x64, Linux x64 and macOS arm64
and x64. It launches the embedded interpreter in isolated mode with an empty
PATH and checks the actual RPC handshake. The Windows preview bundles Desktop
and Core. CI artifacts are unsigned previews and expire. Never install them
through the updater.

## Offline candidate preparation

Use a trusted checkout at the exact build commit with Python 3.12 and
cryptography. Keep Core and Desktop in separate, clean staging directories.
Run the normal wheel and OS export first with
`python tools/build_release.py --out dist/core-release`. Copy the matching
`core-<target>.zip` or `.tar.gz` archives from CI into that directory. For
Desktop, place the Windows preview ZIP in a separate directory under the name
`desktop-x86_64-pc-windows-msvc.zip`. Use only artifacts from the same commit.

Run these commands on the signing machine. Use separate raw Ed25519 key files
outside the repository and staging directory. Never ship a private key.
The verifier needs a public key provisioned independently of the download.

```sh
python tools/distribution.py stage dist/core-release studio
python tools/distribution.py sign dist/core-release "$SIGNING_KEY_FILE"
python tools/distribution.py verify dist/core-release studio "$TRUSTED_PUBLIC_KEY_FILE" 0.2.3
python tools/distribution.py stage dist/desktop-release desktop
python tools/distribution.py sign dist/desktop-release "$SIGNING_KEY_FILE"
python tools/distribution.py verify dist/desktop-release desktop "$TRUSTED_PUBLIC_KEY_FILE" 0.1.0
```

Verify in a private staging directory before opening any archive. Only use
assets listed in the verified manifest. The verifier checks the entire set,
including file sizes and digests. It does not extract files. These commands
prepare offline candidates. They do not publish or change the wheel release
workflow. Production trust provisioning and integration with Studio updates
are still pending.

## Core 0.2.3 service acceptance

Check the SDK 0.2.1 payload and manager, CLI 0.2.2 wheel and Core 0.2.3
wheel against the trusted candidate manifests. Install the three wheels
in one clean environment. Extract the service check ZIP to another directory.
Run the following outside all checkouts. Substitute the absolute paths and
the SDK ZIP digest from the verified SDK manifest.

```sh
arclet sdk install 0.2.1 --archive /path/to/arclet-sdk-0.2.1.zip --archive-sha256 DIGEST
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

CLI 0.2.1 lacks the stdio entry point. CLI 0.2.2 continues to default new
projects to SDK 0.2.0. Service examples explicitly select SDK 0.2.1.
The OS source export retains its SDK 0.2.0 baseline. The candidate records
the OS and Network revisions used for compatibility checks.
