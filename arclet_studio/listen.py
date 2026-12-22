"""A sound or a song of the game as a WAV file, played by the mixer of the console in the simulator."""
import hashlib
import json
from pathlib import Path
import subprocess
import tempfile

from . import simulation
from .platform_io import worker_options

LONGEST = 30  # seconds
FPS = 30
CODE = """#include <arclet/arclet.h>
#include "assets.h"
extern "C" int game_main() {
  if (arc::openCanvas() != 0) return -1;
  arc::frameRate(%(fps)d);
  for (int frame = 0; arc::running(); frame++) {
    arc::nextFrame();
    if (!frame) {
%(play)s
    }
    arc::clear(0);
    arc::pixel(frame %% 100, 0, 7);  // an unchanged picture is not shown again
    arc::endFrame();
  }
  return 0;
}
"""
SAMPLE = """      arc_sys->audio->sample(1, &%(name)s, %(volume)d);"""
SONG = """      arc::music(%(name)s);"""
STEREO = "#ifdef ARC_AUDIO_STEREO\n      %s\n#endif\n"


def record(pin, folder, inputs, manifest, entry, seconds, volume, pan):
    """Returns the path of the WAV file. `inputs` are the files of `manifest` by their names."""
    song = entry["type"] == "song"
    play = STEREO % (f"arc::musicMix({volume}, {pan});" if song else f"arc::pan(1, {pan});") + \
        (SONG if song else SAMPLE) % dict(name=entry["name"], volume=volume)
    code = CODE % dict(fps=FPS, play=play)
    frames = max(3, round(min(seconds, LONGEST) * FPS) + 3)
    key = hashlib.sha256(json.dumps([pin, code, frames, manifest, [[n, hashlib.sha256(d).hexdigest()] for n, d in sorted(inputs.items())]],
                                    sort_keys=True).encode()).hexdigest()
    saved = folder / (key + ".wav")
    if saved.exists():
        return saved
    folder.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="arclet-listen-") as work:
        game = Path(work) / "listen"
        for name, data in inputs.items():
            (game / "sound" / name).parent.mkdir(parents=True, exist_ok=True)
            (game / "sound" / name).write_bytes(data)
        moved = [{**e, **{k: "sound/" + e[k] for k in ("file", "mono_file") if k in e}} for e in manifest]
        (game / "assets.json").write_text(json.dumps(moved), encoding="utf-8")
        (game / "game.json").write_text(json.dumps(dict(sdk=pin, id="listen", name="Listen", version="0.1.0", display=["mono"])))
        (game / "main.cpp").write_text(code, encoding="utf-8")
        wav = Path(work) / "sound.wav"
        try:
            with simulation(game, capture=True) as binary:
                subprocess.run([binary, "--display", "mono", "--frames", str(frames), "--wav", wav], check=True, timeout=30,
                               stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, cwd=work, **worker_options())
        except (subprocess.CalledProcessError, subprocess.TimeoutExpired) as exc:
            raise ValueError("The sound cannot be played: " + (str(exc.output or "").strip()[-400:] or "the simulator stopped")) from None
        for old in sorted(folder.glob("*.wav"), key=lambda p: p.stat().st_mtime)[:-20]:
            old.unlink(missing_ok=True)
        part = saved.with_suffix(".part")
        part.write_bytes(wav.read_bytes())
        part.replace(saved)
    return saved
