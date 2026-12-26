"""Left and right of a game's sound, from the WAV file and assets.json to what the simulator plays."""
import json
import os
from pathlib import Path
import struct
import subprocess
import sys
import tempfile
import wave

from arclet_sdk import sdk_root

# Every step lasts ten frames. The sides that are heard: left, right, both.
CODE = """#include <arclet/arclet.h>
#include "assets.h"
extern "C" int game_main() {
  static int16_t queue[2048], pcm[256];
  if (arc::openCanvas() != 0) return -1;
  arc::frameRate(30);
  for (int frame = 0; arc::running(); frame++) {
    arc::nextFrame();
    if (frame == 0) { arc::pan(1, -100); arc::note(1, ARC_WAVE_SQUARE, 500, 10, 0); }
    if (frame == 10) arc::pan(1, 100);
    if (frame == 20) arc::pan(1, 0);
    if (frame == 30) { arc_sys->audio->stop(1); arc_sys->audio->sample(2, &wide, 10); }
    if (frame == 40) { arc_sys->audio->stop(2); arc::streamOpenStereo(queue, 1024, 22050); }
    for (int i = 0; i < 256; i += 2) { pcm[i] = 0; pcm[i + 1] = i & 32 ? 9000 : -9000; }
    if (frame >= 40) while (arc::streamSpace() >= 128) arc::streamWrite(pcm, 128);
    arc::clear(0);
    arc::pixel(frame, 0, 7);  // an unchanged picture is not shown again
    arc::endFrame();
  }
  return 0;
}
"""
HEARD = [(1, 0), (0, 1), (1, 1), (1, 0), (0, 1)]


def main():
    version = os.environ.get("ARCLET_SDK_PIN", "0.2.11")
    if "ARC_AUDIO_STEREO" not in (sdk_root(version) / "engine/include/arclet/system_api.h").read_text():
        print("skipped: stereo needs a newer SDK")
        return
    with tempfile.TemporaryDirectory() as work:
        game = Path(work) / "stereo"
        (game / "src").mkdir(parents=True)
        (game / "game.json").write_text(json.dumps(dict(sdk=version, id="stereo", name="Stereo", version="0.1.0", display=["mono"])))
        (game / "assets.json").write_text(json.dumps([dict(type="sample", name="wide", file="wide.wav", loop=True, stereo=True)]))
        (game / "src/main.cpp").write_text(CODE)
        with wave.open(str(game / "wide.wav"), "wb") as out:
            out.setparams((2, 2, 11025, 0, "NONE", None))
            out.writeframes(b"".join(struct.pack("<hh", 12000 if i & 8 else -12000, 0) for i in range(64)))
        sound = Path(work) / "sound.wav"
        subprocess.run([sys.executable, "-m", "arclet_studio", "sim", game, "--display", "mono", "--frames", "50", "--wav", sound],
                       cwd=work, check=True, timeout=120)
        with wave.open(str(sound)) as file:
            assert (file.getnchannels(), file.getframerate()) == (2, 22050)
            data = struct.unpack(f"<{file.getnframes() * 2}h", file.readframes(file.getnframes()))
        step = len(data) // 10  # frames in a step
        for number, sides in enumerate(HEARD):
            middle = data[2 * (number * step + step // 4):2 * (number * step + step * 3 // 4)]
            loud = [max(map(abs, middle[side::2])) for side in (0, 1)]
            assert tuple(int(v > 500) for v in loud) == sides and min(loud) in (0, max(loud)), (number, loud)
        print("Left and right are heard apart")


if __name__ == "__main__":
    main()
