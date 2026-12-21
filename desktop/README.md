# Arclet Studio UI

A Windows and Linux Flutter desktop prototype for Studio Core protocol 1.0. This viewer
opens a trusted game directory, selects the host display, starts or stops
the simulator, sends input and plots frame intervals. Core owns the project,
SDK, simulation process, saves and session lifecycle. The viewer reads
double-buffered RGB565 frames through a small native FFI adapter. It does
not play audio or implement the future service inspector.

![Studio running Beacon Step](docs/studio-linux.png)

## Software updates

For signed releases on Windows and Linux x64, keep the full extracted directory together. Open **Software updates** to check stable versions, review release notes and apply compatible Core or Desktop updates. Start the original executable again after closing Studio. It resolves the active versions locally, even offline. The project SDK is downloaded separately on confirmation. See [release setup](../tools/DISTRIBUTION.md).

## Windows x64 preview

Open a successful [Portable Studio run](https://github.com/ostapyrih/Arclet-Studio/actions/workflows/portable.yml)
and download **ArcletStudio-Windows-x64-preview** while signed into GitHub.
Extract the entire ZIP into a writable folder and run **ArcletStudio.exe**.
Keep the DLLs, data, updater and core directories together. The preview is unsigned.
The Microsoft Visual C++ x64 runtime may be needed on a clean Windows system.
Use `ArcletStudio.exe --smoke-core` to check the embedded Core and native frame
reader without a game. The process exits with code zero on success.

The preview includes its own Python and SDK manager. Running games still
requires a trusted project, its pinned SDK, and a host C++ compiler with zlib
on PATH (UCRT64 on Windows). Enter the folder containing game.json.
See [portable packaging](../tools/DISTRIBUTION.md).

## Linux source build

Use Flutter 3.32.8, a Linux desktop with GTK 3 development files, CMake,
Clang, Ninja and the matching Studio Core 10.1 source build. From this
directory with the SDK and CLI repositories alongside Arclet-Studio and an active
Python virtual environment, run

```sh
python -m pip install ../../Arclet-SDK ../../Arclet-CLI ..
arclet sdk install 0.2.1 --from ../../Arclet-SDK
flutter pub get
flutter analyze
flutter test
flutter build linux --release
build/linux/x64/release/bundle/arclet_studio_ui --local-core ../../Arclet-SDK/sdk/examples/beacon-step
```

Use `--local-core` to run `arclet-studio` on PATH. With no project argument, enter the path of a game
directory in the dialog. Use the arrow keys to move, Z for A, X for B.
Stop the session to switch displays or projects. Use the telemetry header
button to [dock left or right](docs/studio-docked.png). Drag the separators
to resize panels. The two toolbar toggles hide or restore the panels.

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
