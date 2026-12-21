"""Measure the Linux release viewer and its Core process tree after warm-up."""
import json
import math
import os
from pathlib import Path
import statistics
import subprocess
import sys
import time
from threading import Thread

def sample(pid):
    processes = {}
    for stat in Path('/proc').glob('[0-9]*/stat'):
        try:
            fields = stat.read_text().rsplit(')', 1)[1].split()
        except (FileNotFoundError, ProcessLookupError, PermissionError):
            continue
        processes[int(stat.parent.name)] = (int(fields[1]), int(fields[11])+int(fields[12]),
                                            int(fields[21])*os.sysconf('SC_PAGE_SIZE'))
    if pid not in processes:
        raise ProcessLookupError()
    tree = {pid}
    while True:
        children = {p for p, data in processes.items() if data[0] in tree}
        if children <= tree:
            break
        tree.update(children)
    return processes[pid][1:], tuple(sum(processes[p][i] for p in tree) for i in (1, 2))

def run():
    binary = 'build/linux/x64/release/bundle/arclet_studio_ui'
    with subprocess.Popen([binary, '--local-core', *sys.argv[1:], '--benchmark'], stdout=subprocess.PIPE, text=True) as app:
        snapshots = []
        def monitor():
            while app.poll() is None:
                try:
                    snapshots.append((time.monotonic(), *sample(app.pid)))
                except (FileNotFoundError, ProcessLookupError):
                    break
                time.sleep(.25)
        for line in app.stdout:
            print(line.strip(),flush=True)
            if line.startswith('MEASURE '):
                _, start, ms = line.split()
                Thread(target=monitor,daemon=True).start()
            if line.startswith('RESULT '):
                _, end, now, drawn, skipped, values = line.split()
                seconds = (int(now)-int(ms))/1000
                latency = sorted(map(float,values.split(',')))
                result = dict(seconds=seconds, source_fps=(int(end)-int(start))/seconds,
                              flutter_fps=int(drawn)/seconds, skipped=int(skipped),
                              input_samples=len(latency), median_ms=statistics.median(latency),
                              p95_ms=latency[math.ceil(.95*len(latency))-1])
                for i, key in enumerate(('viewer','tree'),1):
                    duration = snapshots[-1][0]-snapshots[0][0]
                    cpu = (snapshots[-1][i][0]-snapshots[0][i][0])/os.sysconf('SC_CLK_TCK')/duration
                    result[key] = dict(cpu_percent=100*cpu,
                        mean_rss_mib=statistics.mean(s[i][1] for s in snapshots)/2**20)
                print(json.dumps(result,indent=2),flush=True)
        if app.wait() or not snapshots:
            raise SystemExit('Measurement failed')

if __name__ == '__main__':
    run()
