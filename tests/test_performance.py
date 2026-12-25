import struct
import tempfile
import unittest
from pathlib import Path

from arclet_studio import play
from arclet_studio.performance import Performance

SECOND = dict(frames=30, elapsed_ms=1000, fps_x100=3000, mean_frame_us=33333)


class PerformanceTest(unittest.TestCase):
    def test_simulator_tells_what_it_cannot_measure(self):
        p = Performance()
        p.begin(4, "host")
        p.add(dict(SECOND, busy_us=250000, longest_us=12000, heap_used=100, heap_peak=300, heap_limit=163840))
        p.add(dict(SECOND, busy_us=500000, longest_us=20000, heap_used=200, heap_peak=300, heap_limit=163840))
        read = p.read()
        self.assertEqual((read["operation"], read["source"], [r["second"] for r in read["samples"]]), (4, "host", [1, 2]))
        self.assertEqual((read["samples"][0]["busy"], read["samples"][0]["workUs"], read["samples"][1]["fps"]), (25, 8333, 30))
        self.assertEqual(read["summary"]["longestUs"], dict(min=12000, mean=16000, max=20000))
        self.assertEqual(read["missing"], dict.fromkeys(("drawUs", "ramFree", "ramBlock", "stackFree", "cores", "tasks"), "simulator"))
        self.assertEqual(len(p.read(last=1)["samples"]), 1)
        for wrong in (0, 601, "5", True):
            with self.assertRaises(ValueError):
                p.read(last=wrong)

    def test_console(self):
        p = Performance()
        p.begin(1, "usb")
        old = dict(SECOND, last_display_us=900, free_ram=50000, largest_block=30000)
        p.add(old)
        self.assertEqual(p.read()["missing"], dict(workUs="system", longestUs="system", busy="system", heapUsed="system",
                                                   heapPeak="system", heapLimit="system", stackFree="system", cores="developer", tasks="developer"))
        p.add(dict(old, busy_us=900000, stack_free=700))
        p.add(dict(core=1, busy=42.5))
        row = p.read()["samples"][-1]
        self.assertEqual((row["stackFree"], row["cores"], row["busy"]), (700, {"1": 42.5}, 90))
        p.add(dict(SECOND, frames=0, fps_x100=0, mean_frame_us=0, last_display_us=0, busy_us=1000000))
        row = p.read()["samples"][-1]
        self.assertEqual((row["fps"], row["busy"]), (0, 100))
        self.assertFalse({"frameUs", "drawUs", "workUs"} & row.keys())
        p.add(dict(SECOND, elapsed_ms=100))  # the rest of a second when the game ends
        self.assertEqual(len(p.read()["samples"]), 3)

    def test_tasks_of_the_console(self):
        p = Performance()
        p.begin(1, "qemu")
        p.add(dict(task="network", id=11, cpu=9.0, stack_min_free=1))  # before the first second
        for cpu, heap, peak in ((40.0, 60000, 62000), (10.0, 9000, 62000)):
            p.add(SECOND)
            p.add(dict(task="game", id=17, heap=100, peak=200, stack_min_free=6400))
            p.add(dict(task="network", id=11, cpu=cpu, heap=heap, peak=peak, stack_min_free=3900))
            p.add(dict(task="IDLE1", id=6, cpu=48.0, stack_min_free=800))
        read = p.read()
        self.assertEqual(read["tasks"], [
            dict(name="network", cpu=10.0, cpuMean=25.0, cpuMax=40.0, heap=9000, heapPeak=62000, stackFree=3900),
            dict(name="game", heap=100, heapPeak=200, stackFree=6400)])
        self.assertNotIn("tasks", read["missing"])
        self.assertFalse(any("tasks" in row for row in read["samples"]))
        self.assertEqual(p.read(last=1)["tasks"][0]["cpuMax"], 10.0)
        self.assertEqual(len(p.read()["tasks"]), 2)  # reading takes nothing away

    def test_players(self):
        p = Performance()
        p.begin(1, "host")
        self.assertEqual(p.read()["samples"], [])
        p.add(SECOND, 1)
        p.add(SECOND, 2)
        self.assertEqual((p.read()["player"], p.read(2)["player"], p.read()["players"]), (1, 2, [1, 2]))
        with self.assertRaises(ValueError):
            p.read(3)

    def test_shared_memory(self):
        with tempfile.TemporaryDirectory() as root:
            path = Path(root) / "play"
            path.write_bytes(bytes(play.SIZE))
            live = play.Live(path)
            self.assertIsNone(live.performance())
            def write(number):
                data = bytearray(path.read_bytes())
                data[play.PERFORMANCE:play.PERFORMANCE + 32] = struct.pack("=8I", number, 1001000, 30, 300000, 9000, 10, 20, 30)
                path.write_bytes(data)
            write(1)
            self.assertIsNone(live.performance())
            write(2)
            number, sample = live.performance()
            self.assertEqual((number, sample["fps_x100"], sample["busy_us"], sample["heap_limit"]), (2, 2997, 300000, 30))
            self.assertIsNone(live.performance(2))


if __name__ == "__main__":
    unittest.main()
