"""Linux acceptance harness. Observe the same game workload outside the profiler."""
import json
import os
from pathlib import Path
import tempfile
import subprocess
from unittest.mock import patch

from arclet_sdk import sdk_root
from arclet_studio import worker
from arclet_studio.profiler import distribution
from arclet_studio.runtime import Runtime


def usage(pids):
    # The worker process and its three direct children. Compilers exit before running.

    cpu, rss = 0, 0
    for pid in pids:
        try:
            values = Path(f"/proc/{pid}/stat").read_text().rsplit(")", 1)[1].split()
            cpu += int(values[11]) + int(values[12])
            rss += int(values[21])
        except FileNotFoundError:
            pass
    return cpu, rss * os.sysconf("SC_PAGE_SIZE")


def measure(enabled):
    durations = []
    pids = [os.getpid()]

    class Tracked(subprocess.Popen):
        def __init__(self,*args,**kwargs):
            super().__init__(*args,**kwargs)
            pids.append(self.pid)
    first = last = peak = ingress = egress = 0
    active = False

    class Measured(Runtime):
        def send(self, inst, seat, kind, payload=b""):
            nonlocal egress
            super().send(inst, seat, kind, payload)
            egress += 31 + (4 if kind == 129 else len(payload))

        def relay(self, data, address):
            nonlocal ingress
            ingress += len(data)
            super().relay(data, address)

        def pump(self):
            nonlocal last, peak
            super().pump()
            if active:
                cpu, rss = usage(pids)
                last, peak = max(last, cpu), max(peak, rss)

    def emit(event, **fields):
        nonlocal first, active
        if event == "running":
            first, _ = usage(pids)
            active = True
        if event == "runtime.client":
            durations.append(fields["clientUs"])
        # Serialize telemetry as in the Studio worker. No GUI or IPC consumer.
        json.dumps(dict(event=event, **fields))

    with tempfile.TemporaryDirectory() as work, patch.object(worker, "Runtime", Measured), patch.object(subprocess, "Popen", Tracked):
        clients = []
        for player in (1, 2):
            folder = Path(work) / str(player)
            folder.mkdir()
            media = folder / "media"
            with media.open("wb") as file:
                file.truncate(8+2*(8+128*64*2+16384))
            clients.append(dict(media=str(media), saves=str(folder), player=player))
        result = worker.host(dict(root=str(sdk_root("0.2.2") / "sdk/examples/profile-demo"),
                                  work=work, profileRuntime=enabled, runtime=str(Path(work)/"data.sqlite"),
                                  capacity=4, player=1, clients=clients, version="0.1.0",
                                  display="mono", frames=0), emit)
        assert result == 0 and len(durations)==32, (result, durations)
    return dict(enabled=enabled, calls=len(durations), clientP95Us=distribution(durations)["p95"],
                cpuMs=round((last-first)*1000/os.sysconf("SC_CLK_TCK")),
                rssKiB=peak//1024, ingress=ingress, egress=egress)


if __name__ == "__main__":
    # Supply an open control pipe to the worker in non-interactive terminals.
    read, write = os.pipe()
    os.dup2(read, 0)
    for enabled in (False, True, True, False, False, True):
        print(json.dumps(measure(enabled)), flush=True)
