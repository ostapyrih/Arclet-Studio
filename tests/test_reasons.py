"""The window translates what Core says, so the two must stay the same text."""
from pathlib import Path
import re
import unittest

ROOT = Path(__file__).resolve().parents[1]


class ReasonsTest(unittest.TestCase):
    def test_core_says_every_reason(self):
        table = (ROOT / "desktop/lib/reasons.dart").read_text(encoding="utf-8").partition("const _inside")[0]
        said = "".join(p.read_text(encoding="utf-8") for p in (ROOT / "arclet_studio").glob("*.py"))
        said = re.sub(r'"\s*\n\s*f?"', "", said) + (ROOT / "desktop/lib/studio.dart").read_text(encoding="utf-8")
        keys = re.findall(r"^  '([^']+)':", table, re.M)
        self.assertGreater(len(keys), 50)
        for key in keys:
            for part in re.split(r"\{\d\}(?:: )?", key):
                self.assertIn(part, said, key)


if __name__ == "__main__":
    unittest.main()
