# Arclet Studio Desktop

A Flutter client of Studio Core for Windows, macOS and Linux. Core owns the project,
SDKs, simulation, saves and Local services. Desktop shows them and reads
double-buffered RGB565 frames and the sound of the game through a small native FFI adapter.

![A new game running in Studio](docs/studio-linux.png)

Studio starts with the **manager**: recent games, open a folder, create a game,
download one from GitHub. Each project opens in an **editor** window of its own,
and two more windows open when they are needed.

| Editor | What it holds |
| --- | --- |
| Top bar | Local or Development, the whole game or the open scene, the console to run on and a second one, run, pause, one frame, stop; the View menu with the panels, Devices, Store and Settings |
| Left | the hierarchy of the scene, or Git: changes, commit, branches, history, Pull and Push |
| Centre | tabs: Scene, Game, opened files, a Git comparison. The game can stand beside the scene |
| Right | the Inspector of the chosen object or asset, and the values of the running game: click an object in the game to see its own |
| Bottom | Project (files and assets), Console, Services, Profiler |

A game with its own code has the same window without the scene, the hierarchy and
the Inspector; its files stand on the left. Panels change size and hide
(Ctrl+B, Ctrl+J, Ctrl+I), Ctrl+1 to Ctrl+9 choose a tab, Ctrl+W closes it.

| Window | What it holds |
| --- | --- |
| Devices | virtual consoles and boards on USB, their games and players, the tools they need; a console that is on, with its screen and buttons |
| Settings and Store | the game, its Store page, versions and review, Arclet ID, SDK versions, AI agents, updates, look and language |

Every window is a process with its own Core, so a failure in one project leaves
the others running. A project that is already open comes forward instead of
opening twice (`lib/windows.dart`). The sign-in is the one of `arclet login`, kept
by the system. Updates install from Settings, which waits until the other windows are
closed.

Games with `sessions` for two or more players offer **2 players**: click a screen
to give it the keyboard. Language, theme and recent
projects are kept in `ARCLET_HOME/studio/desktop.json`, the editor layout in
`editor.json` beside it.

![Local service requests](docs/studio-services.png)

`lib/studio.dart` holds the state and talks to Core. Widgets only read it.
Visible text lives in `lib/strings.dart` in both languages, colours in `lib/theme.dart`.

## Install

Open [Releases](https://github.com/ostapyrih/Arclet-Studio/releases) and take the newest `desktop-v` release.

- **Windows 10 and 11, x64:** run `ArcletStudio-Setup-X.Y.Z.exe`. It needs no
  administrator rights and brings the C++ compiler for games. The program has no
  Microsoft certificate yet, so SmartScreen may ask: **More info → Run anyway**.
- **Ubuntu 22.04+ and Debian 12+, x64:** `sudo apt install ./arclet-studio_X.Y.Z_amd64.deb`.
  This also installs g++ and zlib.
- **macOS 13+:** open `ArcletStudio-X.Y.Z-arm64.dmg` (Apple silicon) or `-x64.dmg` (Intel) and
  drag the app to Applications. It has no Apple signature, so macOS stops the first start: allow it once in
  System Settings → Privacy & Security → Open Anyway. The compiler and git come from Apple's Command
  Line Tools; Studio offers to install them.

Later versions install from **Settings**, which checks their signature. The
project SDK is downloaded separately on confirmation. The `desktop-*` archives in
a release are for the updater. See [packaging](../tools/DISTRIBUTION.md).

`--smoke-core` checks the embedded Core and the native frame reader, and
`--smoke-game` also installs the SDK, creates a game and runs it.
`--smoke-windows` opens an editor, asks for the same project again and restarts
it after a crash. All exit with code zero on success.

## Linux source build

Use Flutter 3.32.8, a Linux desktop with GTK 3 development files, CMake,
Clang, Ninja and the matching Studio Core 10.1 source build. From this
directory with the SDK and CLI repositories alongside Arclet-Studio and an active
Python virtual environment, run

```sh
python -m pip install ../../Arclet-SDK ../../Arclet-CLI ..
arclet sdk install 0.2.10 --from ../../Arclet-SDK
flutter pub get
flutter analyze
flutter test
flutter build linux --release
build/linux/x64/release/bundle/arclet_studio_ui --local-core ../../Arclet-SDK/sdk/examples/beacon-step
```

Use `--local-core` to run `arclet-studio` on PATH. A project argument opens the
editor of that game; without one the manager opens. Use the arrow keys to
move, Z for A, X for B, F5 to run and Shift+F5 to stop.

## Reproduce the benchmark

```sh
python tool/measure.py ../../Arclet-SDK/sdk/examples/beacon-step --mono
python tool/measure.py ../../Arclet-SDK/sdk/examples/beacon-step
```

Run one instance at a time in a visible, unobstructed window. The benchmark
depends on Beacon Step being stationary between jumps. During a 15 second
sample after two seconds of warm-up, it issues A every 943 ms on a new game
frame. It measures to the Flutter post-frame callback for the first changed
image. This excludes keyboard hardware, GPU completion and display scanout.
Viewer FPS counts callbacks for distinct submitted game images. Skipped
sequences count gaps when reading Core. A Flutter frame can be superseded
even when all Core sequences were read.

The sampler reads Linux process statistics every 250 ms. CPU uses one
logical core as 100%. Tree RSS sums resident pages across the viewer, Core,
worker and game, potentially counting shared pages twice. X server cost and
initial compilation are excluded. See [measurements](docs/measurements.md).
