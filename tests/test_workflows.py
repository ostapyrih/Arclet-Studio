import re
import unittest
from pathlib import Path

FOLDER = Path(__file__).resolve().parents[1] / ".github/workflows"


@unittest.skipUnless(FOLDER.is_dir(), "not a checkout")
class WorkflowsTest(unittest.TestCase):
    def test_one_sdk_commit(self):
        """A release must be built with the SDK Manager that CI checked."""
        pins = {pin for path in FOLDER.glob("*.yml")
                for pin in re.findall(r"Arclet-SDK\.git@(\w+)", path.read_text(encoding="utf-8"))}
        self.assertEqual(len(pins), 1, pins)
