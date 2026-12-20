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
