"""Temporary: starts a virtual console many times and tells what one that hangs was doing."""
import json, sys, tempfile, time
from pathlib import Path
from arclet_studio import console, devices, tools

def monitor(panel, line):
    panel.monitor.write(json.dumps(dict(execute="human-monitor-command", arguments={"command-line": line})).encode() + b"\n")
    panel.monitor.flush()
    while True:
        reply = json.loads(panel.monitor.readline())
        if "return" in reply or "error" in reply:
            return str(reply.get("return", reply)).replace("\r", "")

hardware, count, bad = sys.argv[1], int(sys.argv[2]), 0
tools.install("emulator"); tools.environment()
seen = {}
real = console.Panel.connect
def connect(self, stack, line):
    real(self, stack, line); seen["panel"] = self
console.Panel.connect = connect
reply = console.studio_reply
def limited(conn, proc, timeout, on_log=None, **k):
    try:
        return reply(conn, proc, min(timeout, 25), on_log, **k)
    except console.NoReply as exc:
        panel = seen["panel"]
        print("HANG", exc, "buffer", bytes(conn.conn.buffer)[-300:], flush=True)
        panel.ended.set(); time.sleep(.6)
        for _ in range(3):
            regs = monitor(panel, "info registers -a")
            print("\n".join(l for l in regs.splitlines() if any(w in l for w in ("CPU#", "PC=", "PS=", "EXCCAUSE", "EPC1", "A00", "A04"))), flush=True)
            time.sleep(.5)
        print(monitor(panel, "info chardev"), monitor(panel, "info status"), flush=True)
        raise
console.studio_reply = limited
with tempfile.TemporaryDirectory() as work:
    for number in range(count):
        kind, media, lines, start = devices.HARDWARE[hardware], Path(work) / "m", [], time.monotonic()
        media.write_bytes(bytes(8 + 2 * (8 + kind.width * kind.height * 2 + console.SAMPLES * 2)))
        ident = devices.create(hardware)["id"]
        try:
            with console.session(dict(device=ident, media=str(media), package=str(Path(__file__).with_name('fixtures') / 'beacon-step.arc')), lambda e, **d: lines.append(f"{time.monotonic() - start:5.1f} {d.get('text')}")):
                took = time.monotonic() - start
                if took > 20:
                    bad += 1; print(number, "SLOW", *lines, sep="\n   ")
                print(number, "ready", round(took, 1), flush=True)
        except Exception as exc:
            bad += 1; print(number, "FAILED", exc, *lines, sep="\n   ", flush=True)
        finally:
            devices.remove(ident)
print("hangs", bad, "of", count)
