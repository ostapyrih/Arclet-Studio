"""The build cache: a stale file is never used, a broken one is compiled again."""
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

from arclet_studio import objects

CXX = os.environ.get("CXX") or ("g++" if os.name == "nt" else "c++")


@unittest.skipUnless(shutil.which(CXX), "needs a compiler")
class ObjectsTest(unittest.TestCase):
    def setUp(self):
        work = tempfile.TemporaryDirectory()
        self.addCleanup(work.cleanup)
        self.root = Path(work.name) / "my game #1"
        (self.root / "late").mkdir(parents=True)
        self.source = self.root / "main.cpp"
        self.source.write_text('#include "size.h"\nint size() { int unused; return SIZE; }\n')
        (self.root / "size.h").write_text("#define SIZE 1\n")
        self.cache = Path(work.name) / "cache"
        self.builds = 0

    def build(self, *flags):
        """Returns the object, the messages and whether the compiler ran. Every build has a folder of its own."""
        for memory in (objects.content, objects.headers):
            memory.cache_clear()
        self.builds += 1
        folder = self.root.parent / f"build{self.builds}"
        folder.mkdir()
        (folder / "made.h").write_text("#define MADE 1\n")
        target, runs, run = folder / "main.o", [], subprocess.run

        def spy(*args, **kw):
            runs.append(args)
            return run(*args, **kw)

        with patch.object(objects.subprocess, "run", spy):
            code, output = objects.Cache(self.cache, folder).compile(
                [CXX, "-Wall", *flags, f"-I{self.root / 'late'}", f"-I{folder}", "-c", str(self.source), "-o", str(target)])
        return (target.read_bytes() if code == 0 else None), output, bool(runs)

    def test_only_what_is_the_same_is_used_again(self):
        first, warning, ran = self.build()
        self.assertTrue(ran)
        self.assertIn("unused", warning)
        self.assertEqual(self.build(), (first, warning, False))
        os.utime(self.source)  # the time means nothing
        self.assertFalse(self.build()[2])
        self.assertTrue(self.build("-O2")[2])
        (self.root / "size.h").write_text("#define SIZE 2\n")
        second = self.build()
        self.assertTrue(second[2])
        self.assertNotEqual(second[0], first)
        (self.root / "size.h").write_text("#define SIZE 1\n")
        self.assertEqual(self.build(), (first, warning, False))

    def test_a_new_header_may_hide_the_old_one(self):
        self.source.write_text("#include <made.h>\nint made() { return MADE; }\n")
        first = self.build()
        self.assertFalse(self.build()[2])
        (self.root / "late/made.h").write_text("#define MADE 7\n")
        second = self.build()
        self.assertTrue(second[2])
        self.assertNotEqual(second[0], first[0])

    def test_broken_files_are_compiled_again(self):
        first = self.build()
        for path in self.cache.glob("*/*"):
            path.write_bytes(path.read_bytes()[:9])
            self.assertEqual(self.build(), first)
            self.assertFalse(self.build()[2])

    def test_errors_and_the_clock_are_not_kept(self):
        for text in ("int broken( {\n", "const char *when() { return __TIME__; }\n"):
            self.source.write_text(text)
            self.assertTrue(self.build()[2])
            self.assertTrue(self.build()[2])
        self.assertEqual(objects.size(self.cache), 0)

    def test_the_oldest_go_first(self):
        self.build()
        for path in self.cache.glob("*/*"):
            os.utime(path, (1, 1))
        old = objects.size(self.cache)
        self.build("-O2")
        objects.trim(self.cache, objects.size(self.cache) - 1)
        self.assertLess(objects.size(self.cache), old * 2)
        self.assertFalse(self.build("-O2")[2])
        self.assertTrue(self.build()[2])
        objects.clear(self.cache)
        self.assertEqual(objects.size(self.cache), 0)

    def test_as_a_launcher(self):
        out = self.root / "plain.o"
        command = [CXX, "-Wall", "-c", str(self.source), "-o"]
        subprocess.run([*command, str(out)], check=True, capture_output=True)
        for name in ("one.o", "two.o"):
            done = subprocess.run([sys.executable, "-IB", objects.__file__, *command, str(self.root / name)],
                                  env=dict(os.environ, ARCLET_OBJECTS=str(self.cache), ARCLET_BUILD_DIR=str(self.root.parent)),
                                  capture_output=True, text=True)
            self.assertEqual(done.returncode, 0, done.stderr)
            self.assertIn("unused", done.stderr)
            self.assertEqual((self.root / name).read_bytes(), out.read_bytes())
        self.source.write_text("int broken( {\n")
        done = subprocess.run([sys.executable, "-IB", objects.__file__, *command, str(out)],
                              env=dict(os.environ, ARCLET_OBJECTS=str(self.cache), ARCLET_BUILD_DIR=str(self.root)), capture_output=True)
        self.assertNotEqual(done.returncode, 0)


if __name__ == "__main__":
    unittest.main()
