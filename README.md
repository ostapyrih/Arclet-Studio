# Arclet Studio

Arclet Studio makes games for Arclet consoles. **Studio Desktop** is the program with
the editor of 2D and 3D scenes, code, assets, Git, virtual consoles and the Store page.
**Studio Core** in this package is the engine under it, which also works from the command
line: fast host simulation, prebuilt developer firmware in Espressif QEMU, USB deployment,
profiling, console logs and the SDL console panel. Core delegates builds to the SDK.
Explicit remote sync uses the optional network adapter registered by Arclet CLI.

**[Studio Core guide](https://ostapyrih.github.io/Arclet-Docs/studio/) · [Installation](https://ostapyrih.github.io/Arclet-Docs/cli-install/)** · [Українською](https://ostapyrih.github.io/Arclet-Docs/uk/studio/)

## Desktop

The [Flutter desktop client](desktop/README.md) lives in `desktop/` alongside
the Python and C++ Core in `arclet_studio/`. Desktop calls the local protocol.
The Core wheel and CLI work without Flutter. Core uses `vX.Y.Z` release tags.
Install it from a `desktop-vX.Y.Z` release: `ArcletStudio-Setup` for Windows, the `.dmg` for macOS (arm64 or x64) or the `.deb` for Linux.

## Install from source

Use Python 3.10+ on Linux, macOS or Windows. To install released wheels instead, follow the
[installation guide](https://ostapyrih.github.io/Arclet-Docs/cli-install/).

```sh
git clone https://github.com/ostapyrih/Arclet-SDK.git
git clone https://github.com/ostapyrih/Arclet-CLI.git
git clone https://github.com/ostapyrih/Arclet-Studio.git
python3 -m venv .venv
. .venv/bin/activate
python -m pip install ./Arclet-SDK ./Arclet-CLI ./Arclet-Studio
arclet sdk install 0.2.10 --from ./Arclet-SDK
arclet-studio run --profiles
arclet-studio sim Arclet-SDK/sdk/examples/beacon-step --display mono --frames 90
```

The local simulator works without the CLI.
The host simulator needs a C++17 compiler and zlib development headers.
Windows builds use MSYS2 UCRT64 GCC and zlib with the UCRT64 bin directory
on PATH. Use SDK 0.2.10 sources for Windows native builds. The standalone
SDL QEMU panel uses POSIX descriptors. Use headless sessions on Windows.
SDL2 is only needed for windows, controls and audio. Game projects pin the SDK
in `game.json`. The host engine runs the native game ABI 1.0 of SDK 0.2.10
(the frame API of PLAN §2.7: images and fonts by number, game surfaces, effects and
`gfx_pick`, and 3D through `r3d_*`); a game pinned to an incompatible ABI is refused with a message
to rebuild it. A game with the `3d` feature runs with the SDK's software 3D driver linked
in, the one a console loads next to it.
The `online` action also runs matchmaking and Runtime instances without a console.
Studio host sessions can use [Cloud Database](PROTOCOL.md#local-cloud-database), [Cloud Storage](PROTOCOL.md#cloud-storage), [Achievements](PROTOCOL.md#local-achievements), [two-player Matchmaking](PROTOCOL.md#local-matchmaking) and [Runtime](PROTOCOL.md#local-runtime) offline. Use the [Runtime profiler](PROTOCOL.md#runtime-profiler) to trace RPCs and compare runs. For native builds, use the [SDK toolchain](https://github.com/ostapyrih/Arclet-SDK).
A project built through Studio and [CLI](https://github.com/ostapyrih/Arclet-CLI)
uses the same SDK, signing configuration and output directory.

## Local Studio protocol

Run `arclet-studio serve --stdio` or `arclet serve --stdio` from matching
source builds. Start with `core.info`. See [protocol 1.0](PROTOCOL.md) for
project operations, session events, cancellation and binary media.

## AI agents (MCP)

`arclet-studio mcp <game folder>` lets Claude Code, Codex and other MCP clients build
a game: scenes, assets, scripts, runs, buttons, screenshots, the console and local services.

```sh
cd jumper
claude mcp add arclet -- arclet mcp "$PWD"
```

Studio Desktop shows the exact command in **Settings → AI agents**. When the game is open there,
the agent works in that window: you see its changes, can undo them, and confirm deletions.
See [the protocol](PROTOCOL.md#agents-mcp).

## Core API

```python
from arclet_studio import build_info, simulation
import subprocess

package, compatibility = build_info("jumper")
with simulation("jumper") as executable:
    subprocess.run([executable, "--frames", "60"], check=True)
```

`arclet-studio inspect build/jumper.arc --json` reads the same build report
as the CLI, without running the game. It contains SDK, minimum Arclet OS,
ABI and declared hardware capability requirements. Rebuild pre-release
packages with SDK 0.2.10 before running them.

Plain `arclet-studio sim` and bare simulator processes have no Cloud Data
transport. A host game started through Core in Local mode can use SQLite
when it declares `cloud-database`. Files and Development access remain disabled.

To test the stock SDK example with two players, install Core from this
checkout and the project SDK, then run

```sh
python tests/database_smoke.py ../Arclet-SDK/sdk/examples/database-demo
```

The host simulation executable and resources live only for the context lifetime.
The engine implementation is a pinned host source snapshot; the ABI, assets,
services headers, game sources and the software 3D driver come from the game's
installed SDK. The host simulator is not a physical performance benchmark.

## Emulator and USB

Studio Desktop installs the emulator and the compiler for consoles from its Devices window,
where virtual consoles are created, reset and deleted. For the command line set
`ARCLET_QEMU` to Espressif's qemu-system-xtensa. To boot the Arclet OS
launcher, run `arclet-studio run --profile h1` (or `kodeck-v05` or
`breadboard-mono`). First boot fetches and verifies one official Studio S3
factory image. It needs no Arclet source or PlatformIO. Later launches keep
existing flash and OTA updates intact; incompatible legacy flash is left
untouched. Back it up before migrating.

Game uploads, installed-ID launch and `--test-build` use **developer**
firmware. For that mode, set `ARCLET_STUDIO_FIRMWARE` to a directory
with a `studio-<profile>/firmware.factory.bin` for each board.
`--local-firmware` also opts in to a developer *system* launch.
Developer flash uses a separate `-local.bin` so it cannot overwrite
normal Studio flash.
Use **developer emulator** images, not production updates. Build them separately
in the matching [OS workspace](https://github.com/ostapyrih/Arclet) with
`./arclet bootstrap-toolchain` once, then
`pio run -c os/port/esp32/emulator.ini -e studio-h1` for H1; its output root is
`.pio/studio-build`. A user with prebuilt images needs no OS source or PlatformIO.
Persistent emulator flash lives in `$ARCLET_HOME/studio/flash`.

```sh
arclet-studio build jumper
arclet-studio run jumper/build/jumper.arc --profile h1 --test-build --headless
```

Only run trusted games. Test mode uses fresh offline emulator flash, removes the
signature envelope in memory and never writes to a board. For a normal signed
launch, the firmware must trust your signing key. Use U/D/L/R, A/B and Q for
HOME; Ctrl-C ends the session. Kodeck supports X/Y, 1/2, F/H/T/G and optional
SD, audio and battery options; see `arclet-studio run --help`.

Install `python -m pip install './Arclet-Studio[usb]'` for serial support.
`arclet-studio run --devices` lists ports. For a developer board, use
`arclet-studio run jumper --port PORT` or `arclet-studio usb --help` for profiling.
`arclet-studio run GAME --port PORT --development` runs the server's build of this
version in Development on Breadboard Mono, the same as the switch in Studio.
No flashing is performed by Studio. Network multiplayer is an explicit
`arclet-studio online` action, not an implicit build step. Use
`--cloud` to sync OS Save Backups before and after the game;
this is not Cloud Data and does not grant Database access.

## License

GPL-3.0-or-later with the [game-module permission](LICENSING.md).
Includes the host engine and SHA-512 code from
[Arclet de28d31](https://github.com/ostapyrih/Arclet/tree/de28d31aa0ac79bb64db90d1bc6cc7ef8fac8d29);
the 2D renderer (`engine/gfx.*`, `engine/render_*`) comes from Arclet's frame API change.
The original SDK USB adapter retains its [MIT license](LICENSE-SDK).

## Native session API

The same headless session used by the CLI and Studio Desktop is available to
automation. It does not read keyboard input, parse CLI stdout
or start SDL. Run it in a worker: entering the context builds or loads the
project and starts the emulator, and each poll waits briefly for UART input.

```python
from pathlib import Path
from arclet_studio import NativeRequest, native_session

target = NativeRequest(Path("jumper"), profile="h1", isolated=True)
with native_session(target, on_log=print) as game:
    game.send_input(b"Q")  # request HOME
    while game.exit_code is None:
        line = game.poll()
        if line:
            print(line)
```

For automation, apply a deadline and always leave the context on failure.
Normal QEMU flash is persistent; `isolated=True` opts into the offline
temporary test path. Install the CI Core wheel with the SDK manager from
a local wheelhouse, just as for CLI. The Core wheel does not contain QEMU,
firmware images, or native compiler executables.

To check a real native developer image headlessly, supply a trusted package:

```sh
python tests/qemu_smoke.py jumper/build/jumper.arc --profile h1
```

## Published versions

Tool releases use a tag matching the wheel version. See the
[latest release](https://github.com/ostapyrih/Arclet-Studio/releases/latest) and the [version matrix](https://ostapyrih.github.io/Arclet-Docs/versions/).
Each GitHub Release has `release.json` (version, source commit, compatibility
and asset digests) and `SHA256SUMS` for the Python package. Every archive for a
system has its own signed manifest beside it, such as
`core-x86_64-pc-windows-msvc.json`, and appears when that system is built.
When upgrading a fixed dependency, use a new tag rather than replacing an
asset. Arclet OS also pins each required archive digest in its own lockfile.

Maintainers: merge the intended version to main, verify the Release candidate
in CI, then push the matching v-tag or run **Actions → Release** on main with
the exact version and `publish: true`. With `publish: false`, that workflow only
produces downloadable artifacts. Publication uses the workflow's repository
permissions; no personal token or firmware signing key is required. There is
no automatic firmware release, and checksums aren't additional signatures.

To regenerate the archives/wheels from committed HEAD with pinned build tools:

```sh
python3.12 -m venv .venv
. .venv/bin/activate
python -m pip install --require-hashes --only-binary=:all: -r tools/release-requirements.txt
python tools/build_release.py --out dist
```

Use an empty dist directory. Source ZIPs use a canonical layout and fixed
metadata. Wheels use the commit timestamp and pinned packaging tools; compare
when using the same Python/build toolchain.

Each release also has `arclet-studio-os-<version>.zip` with only the host support
sources consumed by Arclet OS and their license. OS builds extract that archive;
they do not install Studio, Qt or a GUI.

New virtual consoles use the signed Studio S3 manifest in the [Arclet OS release](https://github.com/ostapyrih/Arclet/releases/latest). Existing virtual flash is kept. While the first combined release is pending, the launcher can still read the previous signed Studio channel.
