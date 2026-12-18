"""Check the exact native artifact without signing, flashing or contacting Store."""
import contextlib
import hashlib
import io
import json
import os
from pathlib import Path
from unittest import TestCase

from arclet_studio import command
from arclet_studio.match import session_action


class SDK016(TestCase):
    def test_reserved_game_record_ordinals(self):
        for retired in (8, 9, 10, 11):
            with self.assertRaisesRegex(ValueError, "Game Records operations are retired"):
                session_action(retired)
        self.assertEqual(session_action(1), "sessionCreate")
        self.assertEqual(session_action(12), "gameRPC")
        for retired in range(13, 21):
            with self.assertRaisesRegex(ValueError, "Lobby operations are retired"):
                session_action(retired)
        for retired in (21,22,23):
            with self.assertRaisesRegex(ValueError, "Unknown Session"):
                session_action(retired)
        self.assertEqual([session_action(n) for n in (24,25,26)], ["queueJoin","queuePoll","queueCancel"])

    def test_inspect(self):
        file = os.environ.get("ARCLET_STORE_SDK016_FIXTURE")
        if not file:
            self.skipTest("requires isolated CLI-built SDK 0.1.6 package")
        self.assertEqual(hashlib.sha512(Path(file).read_bytes()).hexdigest(),
                         os.environ["ARCLET_STORE_SDK016_FIXTURE_SHA512"])
        out=io.StringIO()
        with contextlib.redirect_stdout(out):
            self.assertEqual(command("inspect", [file, "--json"]),0)
        data = json.loads(out.getvalue())
        self.assertEqual(data["sdk"],"0.1.6")
        self.assertEqual(data["os_floor"],"0.1.43")
        self.assertIn("cloud-database",data["requires"]["features"])
