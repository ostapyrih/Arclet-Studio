"""GitHub from Studio: the sign-in of git, a new repository, and one that exists."""
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import os
from pathlib import Path
import subprocess
import tempfile
import threading
import unittest
from unittest.mock import patch

from arclet_studio import git, github

GOOD = "gho_test"


class Server(BaseHTTPRequestHandler):
    def log_message(self, *_):
        pass

    def do_GET(self):
        self.answer()

    def do_POST(self):
        self.answer(json.loads(self.rfile.read(int(self.headers["Content-Length"]))))

    def answer(self, body=None):
        hub = self.server.hub
        hub.seen.append((self.command, self.path, body))
        if self.headers["Authorization"] != "Bearer " + GOOD:
            code, data = 401, dict(message="Bad credentials")
        elif self.path == "/user":
            code, data = 200, dict(login="Ada", id=7, name=None)
        elif self.path.startswith("/user/orgs"):
            code, data = 403, dict(message="Needs read:org")
        elif body is None:
            code, data = 200, [hub.repository(n, push=n != "readonly") for n in ("game", "readonly")]
        elif body["name"] == "game":
            code, data = 422, dict(message="Repository creation failed.", errors=[dict(message="name already exists on this account")])
        else:
            code, data = 201, hub.repository(body["name"], body["private"], make=True)
        data = json.dumps(data).encode()
        self.send_response(code)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)


class GitHubTest(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.work = Path(folder.name).resolve()
        config = self.work / "config"
        config.write_text("[user]\nname = Ada\nemail = ada@example.com\n")
        env = patch.dict(os.environ, GIT_CONFIG_GLOBAL=str(config), GIT_CONFIG_NOSYSTEM="1", PATH=os.environ["PATH"])
        env.start()
        self.addCleanup(env.stop)
        for name in ("GH_TOKEN", "GITHUB_TOKEN"):
            os.environ.pop(name, None)
        self.addCleanup(patch.stopall)
        which = github.shutil.which
        patch.object(github.shutil, "which", lambda name, *a, **k: None if name == "gh" else which(name, *a, **k)).start()
        server = ThreadingHTTPServer(("127.0.0.1", 0), Server)
        server.hub, self.seen = self, []
        threading.Thread(target=server.serve_forever, daemon=True).start()
        self.addCleanup(server.server_close)
        self.addCleanup(server.shutdown)
        patch.object(github, "API", f"http://127.0.0.1:{server.server_port}").start()
        self.root = self.work / "game"
        self.root.mkdir()
        (self.root / "game.json").write_text('{"id": "game"}\n')

    def signed(self, *tokens):
        """git's own helper: gives the tokens in turn, drops one that is rejected."""
        store = self.work / "tokens"
        store.write_text("".join(t + "\n" for t in tokens), newline="\n")
        script = self.work / "helper"
        path = store.as_posix()
        script.write_text(f'#!/bin/sh\n[ "$1" = get ] && [ -s "{path}" ] && echo username=x && echo "password=$(head -n1 "{path}")"\n'
                          f'[ "$1" = erase ] && tail -n +2 "{path}" > "{path}.new" && mv "{path}.new" "{path}"\nexit 0\n', newline="\n")
        script.chmod(0o755)
        git.run(self.work, "config", "--global", "credential.helper", f"!sh '{script.as_posix()}'", read=False)

    def repository(self, name, private=True, push=True, make=False):
        path = self.work / "hub" / (name + ".git")
        if make:
            subprocess.run(["git", "init", "-q", "--bare", "-b", "main", path], check=True)
        return dict(full_name="Ada/" + name, clone_url=path.as_uri(), private=private, description=None, pushed_at="2026-01-01",
                    permissions=dict(push=push))

    def there(self, name, *refs):
        return git.line(self.work / "hub" / (name + ".git"), "log", "--format=%s", *refs or ["main"]).splitlines()

    def test_reads_with_the_sign_in_of_git(self):
        with self.assertRaises(git.GitError) as error:
            github.read()
        self.assertEqual((error.exception.code, self.seen), ("github", []))
        self.signed(GOOD)
        found = github.read()
        self.assertEqual((found["login"], found["owners"], [r["name"] for r in found["repositories"]]), ("Ada", ["Ada"], ["Ada/game"]))
        self.assertEqual(found["identity"], dict(name="Ada", email="7+Ada@users.noreply.github.com"))
        self.assertNotIn(GOOD, json.dumps(found))

    def test_an_old_token_is_replaced_only_when_a_person_signs_in(self):
        self.signed("gho_old", GOOD)
        with self.assertRaises(git.GitError) as error:
            github.read()
        self.assertEqual(error.exception.code, "github")
        self.assertEqual(github.read(sign_in=True)["login"], "Ada")

    def test_a_new_sign_in_is_kept_by_git(self):
        """Git Credential Manager signs in for `get`, and saves it only after git's `store`."""
        kept, script = (self.work / "kept").as_posix(), self.work / "helper"
        script.write_text(f'#!/bin/sh\nif [ "$1" = store ]; then cat > "{kept}"; exit 0; fi\n[ "$1" = get ] || exit 0\n'
                          f'if [ -s "{kept}" ]; then cat "{kept}"\n'
                          f'elif [ "$GCM_INTERACTIVE" != never ]; then echo username=Ada; echo password={GOOD}; fi\n', newline="\n")
        git.run(self.work, "config", "--global", "credential.helper", f"!sh '{script.as_posix()}'", read=False)
        with self.assertRaises(git.GitError) as error:
            github.read()
        self.assertEqual(error.exception.code, "github")
        self.assertEqual(github.read(sign_in=True)["login"], "Ada")
        self.assertEqual(github.publish(self.root, "new-game")["repository"], "Ada/new-game")

    def test_publishes_a_game_without_history(self):
        self.signed(GOOD)
        for bad in ("", "a b", "..", "x/y", "x.git"):
            with self.assertRaises(git.GitError):
                github.publish(self.root, bad)
        made = github.publish(self.root, "new-game", description="A game")
        self.assertEqual(made["repository"], "Ada/new-game")
        self.assertEqual(self.seen[-1], ("POST", "/user/repos", dict(name="new-game", private=True, description="A game")))
        self.assertEqual(self.there("new-game"), ["First version"])
        state = git.state(self.root)
        self.assertEqual((state["upstream"], state["ahead"]), ("origin/main", 0))
        self.assertNotIn(GOOD, (self.root / ".git/config").read_text())
        with self.assertRaises(git.GitError) as error:
            github.publish(self.root, "again")
        self.assertEqual(error.exception.code, "linked")

    def test_the_author_comes_from_github_when_git_knows_none(self):
        (self.work / "config").write_text("")
        self.signed(GOOD)
        git.init(self.root)
        with self.assertRaises(git.GitError) as error:
            github.link(self.root, self.repository("empty", make=True)["clone_url"])
        self.assertEqual(error.exception.code, "identity")
        github.publish(self.root, "new-game")
        self.assertEqual(git.identity(self.root)["email"], "7+Ada@users.noreply.github.com")
        self.assertEqual(self.there("new-game"), ["First version"])

    def test_a_taken_name_leaves_the_project_alone(self):
        self.signed(GOOD)
        with self.assertRaises(git.GitError) as error:
            github.publish(self.root, "game")
        self.assertEqual(error.exception.code, "github_exists")
        self.assertIsNone(git.state(self.root)["remote"])

    def test_links_an_empty_repository(self):
        url = self.repository("empty", make=True)["clone_url"]
        self.assertEqual(github.link(self.root, url), dict(pushed=True))
        self.assertEqual(self.there("empty"), ["First version"])

    def test_links_a_repository_with_a_readme(self):
        url = self.repository("readme", make=True)["clone_url"]
        git.clone(url, str(self.work / "web"))
        (self.work / "web/README.md").write_text("Hello\n")
        git.commit(self.work / "web", "Readme", ["README.md"])
        git.push(self.work / "web")
        with self.assertRaises(git.GitError) as error:
            github.link(self.root, url)
        self.assertEqual(error.exception.code, "unrelated")
        self.assertIsNone(git.state(self.root)["remote"])
        self.assertEqual(github.link(self.root, url, join=True), dict(pushed=False, conflicts=0))
        self.assertTrue((self.root / "README.md").is_file())
        self.assertEqual(git.state(self.root)["upstream"], "origin/main")
        git.push(self.root)
        self.assertIn("Readme", self.there("readme"))

    def test_links_its_own_copy_and_keeps_the_old_link_on_failure(self):
        url = self.repository("one", make=True)["clone_url"]
        github.link(self.root, url)
        for bad in ((self.work / "nothing.git").as_uri(), "https://user:pass@example.com/x"):
            with self.assertRaises(git.GitError):
                github.link(self.root, bad)
        state = git.state(self.root)
        self.assertEqual((state["remote"]["url"], state["upstream"]), (url, "origin/main"))
        self.assertEqual(github.link(self.root, url), dict(pushed=False))
        self.assertEqual(git.state(self.root)["upstream"], "origin/main")


if __name__ == "__main__":
    unittest.main()
