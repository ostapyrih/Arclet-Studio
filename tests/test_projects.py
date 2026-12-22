import os
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

import arclet_sdk as sdk
from arclet_studio import projects
from arclet_studio.core import Core


class ProjectsTest(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name).resolve()
        env = patch.dict(os.environ, ARCLET_HOME=str(self.root / "home"))
        env.start()
        self.addCleanup(env.stop)
        self.core = Core(lambda _: None)
        self.addCleanup(self.core.close)

    def sdk(self, version, major=1):
        header = self.root / "home/sdks" / version / "engine/include/arclet/abi.h"
        header.parent.mkdir(parents=True)
        header.write_text(f"#define ARC_ABI_MAJOR {major}\n#define ARC_ABI_MINOR 0\n")
        (self.root / "home/sdks" / version / "sdk.json").write_text("{}")

    def test_catalog(self):
        self.sdk("0.2.10")
        self.sdk("0.2.9", major=9)
        with patch.dict(sdk.RELEASES, {"0.2.0": (), "0.1.9": ()}, clear=True):
            rows = projects.catalog()
        self.assertEqual([tuple(r.values()) for r in rows], [
            ("0.2.10", True, False, True, False), ("0.2.9", True, False, False, False),
            ("0.2.0", False, True, True, False), ("0.1.9", False, True, False, False)])

    def test_create(self):
        path = self.root / "new-game"
        with self.assertRaisesRegex(ValueError, "SDK"):
            self.core.create(str(path))
        self.sdk("0.2.0")
        self.sdk("0.2.1")

        def make(root, title, *, pin):
            root.mkdir()
            (root / "game.json").write_text(f'{{"id":"{root.name}","sdk":"{pin}"}}')
            return sdk.Project(root, root.name, root)

        with patch.object(sdk.Project, "create", side_effect=make):
            result = self.core.create(str(path), " Title ")
            self.assertEqual((result["id"], result["sdk"]), ("new-game", "0.2.1"))
            self.assertEqual(self.core.root, path)
            for bad in (str(path), "relative", str(self.root / "missing/game")):
                with self.assertRaises(ValueError):
                    self.core.create(bad)

    def test_features(self):
        game = self.root / "game.json"
        for text, expected in [
                ('{}', (False, False)),
                ('{"sessions":{"max_players":2,"relay":true}}', (False, True)),
                ('{"server":"server/a.cpp","sessions":{"max_players":1,"wasm":true}}', (True, False)),
                ('{"server":"server/a.cpp","sessions":{"max_players":4,"wasm":true}}', (True, True)),
                ('{"sessions":[]}', (False, False))]:
            game.write_text(text)
            found = self.core.features(self.root)
            self.assertEqual((found["runtime"], found["pair"]), expected, text)


if __name__ == "__main__":
    unittest.main()
