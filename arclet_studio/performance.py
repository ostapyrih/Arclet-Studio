"""What each second of a running game costs, from the simulator or a console."""
from collections import deque

SECONDS = 600
# Name here: name in the report, with the unit of the report kept.
METRICS = dict(fps="fps_x100", frameUs="mean_frame_us", workUs="work_us", longestUs="longest_us", busy="busy",
               drawUs="last_display_us", heapUsed="heap_used", heapPeak="heap_peak", heapLimit="heap_limit",
               ramFree="free_ram", ramBlock="largest_block", stackFree="stack_free", cores="cores")
# Measured only by a console: a computer has other memory, stacks and displays.
CONSOLE = ("drawUs", "ramFree", "ramBlock", "stackFree", "cores")


class Performance:
    def __init__(self):
        self.clear()

    def clear(self):
        self.operation, self.target, self.device, self.players = None, None, None, {}

    def begin(self, operation, target, device=None):
        self.clear()
        self.operation, self.target, self.device = operation, target, device

    def add(self, metrics, player=None):
        rows = self.players.setdefault(player, deque(maxlen=SECONDS))
        if "core" in metrics and "busy" in metrics and rows:
            # The developer firmware tells the load of each core after the frames.
            rows[-1].setdefault("cores", {})[str(metrics["core"])] = metrics["busy"]
        if "frames" not in metrics or metrics.get("elapsed_ms", 0) < 500:
            return
        frames, elapsed = metrics["frames"], metrics["elapsed_ms"] * 1000
        row = dict(second=rows[-1]["second"] + 1 if rows else 1, fps=metrics["fps_x100"] / 100)
        for name, source in METRICS.items():
            if name != "fps" and source in metrics:
                row[name] = metrics[source]
        if "busy_us" in metrics:
            row["busy"] = round(min(100, metrics["busy_us"] * 100 / elapsed), 1)
            if frames:
                row["workUs"] = metrics["busy_us"] // frames
        if not frames:
            row.pop("frameUs", None)
            row.pop("drawUs", None)
        rows.append(row)

    def read(self, player=None, last=SECONDS):
        """The measured seconds, oldest first, their spread and why a value is missing."""
        if type(last) is not int or not 1 <= last <= SECONDS:
            raise ValueError(f"last: expected 1 to {SECONDS}")
        if player is None and self.players:
            player = next(iter(self.players))
        elif player is not None and player not in self.players:
            raise ValueError("Unknown player")
        rows = [dict(r) for r in list(self.players.get(player, ()))[-last:]]
        summary, missing = {}, {}
        for name in METRICS:
            values = [r[name] for r in rows if name in r and name != "cores"]
            if values:
                summary[name] = dict(min=min(values), mean=round(sum(values) / len(values), 1), max=max(values))
            elif rows and not any(name in r for r in rows):
                missing[name] = ("simulator" if self.target == "host" and name in CONSOLE
                                 else "developer" if name == "cores"
                                 else "frames" if name in ("frameUs", "drawUs") else "system")
        return dict(operation=self.operation, source=self.target, device=self.device, player=player,
                    players=[p for p in self.players if p is not None], samples=rows, summary=summary, missing=missing)
