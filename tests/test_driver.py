"""The 3D driver that Studio gives a virtual console, against a scripted Store."""
import hashlib
import io
import json
import os
from pathlib import Path
import tempfile
from unittest import TestCase
from unittest.mock import patch

from arclet_studio import driver

BODY, REVISION = b"driver" * 200, "ab" * 32


class Drivers(TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        target = dict(url="https://store.example/soft3d.arc", sha512=hashlib.sha512(BODY).hexdigest())
        row = dict(id="soft3d", kind="driver", version="0.2.0", driver=dict(provides="render3d", priority=0), targets=dict(esp32s3=target))
        self.pages = {driver.STORE + "index.json": json.dumps(dict(revision=REVISION)).encode(),
                      f"{driver.STORE}{REVISION}/system.json": json.dumps(dict(games=[dict(id="store", kind="system"), row])).encode(),
                      target["url"]: BODY}
        self.asked = []
        for patched in (patch.dict(os.environ, ARCLET_HOME=temp.name), patch.object(driver, "urlopen", self.open)):
            patched.start()
            self.addCleanup(patched.stop)
        self.facts = Path(temp.name).resolve() / "studio/drivers/esp32s3.json"

    def open(self, url, timeout):
        self.asked.append(url)
        if url not in self.pages:
            raise OSError("no internet")
        return io.BytesIO(self.pages[url])

    def test_comes_once_and_stays_without_internet(self):
        self.assertEqual(driver.package(), ("soft3d", "0.2.0", BODY))
        self.assertEqual(len(self.asked), 3)
        self.pages.clear()
        self.assertEqual(driver.package()[2], BODY)
        self.assertEqual(len(self.asked), 3)
        os.utime(self.facts, (0, 0))
        self.assertEqual(driver.package()[2], BODY)
        self.assertEqual(len(self.asked), 4)

    def test_says_what_is_wrong(self):
        self.pages["https://store.example/soft3d.arc"] = b"other"
        with self.assertRaisesRegex(ValueError, "3D driver.*damaged"):
            driver.package()
        self.pages.clear()
        with self.assertRaisesRegex(ValueError, "Check the internet"):
            driver.package()

    def test_a_console_gets_it_once(self):
        given, said = {}, []

        class Board:
            def __init__(self, *_):
                pass

            def games(self):
                return [dict(id="dev." + name, version=version) for name, version in given.items()]

            def install(self, body):
                given["soft3d"] = "0.2.0"
        with patch.object(driver, "Board", Board):
            driver.provide(None, "studio-h1", said.append)
            driver.provide(None, "studio-h1", said.append)
        self.assertEqual(said, ["Installing the 3D driver 0.2.0"])

    def test_only_for_games_in_3d(self):
        self.assertTrue(driver.needed(dict(interfaces=dict(core=1, r3d=1))))
        self.assertFalse(driver.needed(dict(interfaces=dict(core=1))))
