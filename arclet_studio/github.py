"""Repositories on GitHub, with the sign-in git already has on this computer.

Git Credential Manager or GitHub CLI signs in, in the browser, and keeps the token. Studio asks git for
it before a request to api.github.com and forgets it after: it is in no file, log, event or protocol."""
import json
import os
import re
import shutil
import subprocess
import tempfile
from pathlib import Path
from urllib.error import HTTPError, URLError
from urllib.parse import quote
from urllib.request import HTTPRedirectHandler, Request, build_opener

from . import git
from .git import GitError

API = "https://api.github.com"
NAME = re.compile(r"[A-Za-z0-9._-]{1,100}")
ASK = b"protocol=https\nhost=github.com\n"


class Stay(HTTPRedirectHandler):
    def redirect_request(self, *_):
        return None  # the token is for this address only


opener = build_opener(Stay)


def credential(action, data=ASK, sign_in=False):
    asks = dict(GCM_INTERACTIVE="auto" if sign_in else "never")
    with tempfile.TemporaryDirectory() as empty:  # outside any project, so none names its own helper
        return git.run(empty, "-c", "core.askPass=", "credential", action, data=data + b"\n", read=False,
                       timeout=300 if sign_in else 20, env=dict(asks, GIT_ASKPASS="", SSH_ASKPASS=""))


def token(sign_in=False):
    """What git would send to github.com and git's whole answer, or None. With `sign_in` its helper may open the browser."""
    try:
        filled = credential("fill", sign_in=sign_in)
        if found := re.search(r"^password=(\S+)$", filled.decode("utf-8", "replace"), re.M):
            return found[1], filled
    except GitError as exc:
        if exc.code == "none":
            raise
    program = shutil.which("gh")
    if program:
        done = subprocess.run([program, "auth", "token", "--hostname", "github.com"], stdin=subprocess.DEVNULL,
                              capture_output=True, text=True, timeout=20,
                              **({"creationflags": subprocess.CREATE_NO_WINDOW} if os.name == "nt" else {}))
        if done.returncode == 0 and re.fullmatch(r"\S+", done.stdout.strip()):
            return done.stdout.strip(), None
    return None, None


class GitHub:
    def __init__(self, sign_in=False):
        self.token, filled = token(sign_in)
        if not self.token:
            raise GitError("Sign in to GitHub: this computer has no sign-in for git yet", "github")
        try:
            self.user = self.ask("/user")
        except GitError as exc:
            if exc.code != "github" or not sign_in:
                raise
            # The saved sign-in is no longer good: git forgets it and signs in anew.
            credential("reject", ASK + b"password=" + self.token.encode() + b"\n")
            self.token, filled = token(True)
            if not self.token:
                raise
            self.user = self.ask("/user")
        if sign_in and filled:
            # A helper keeps a new sign-in only when git says that it worked.
            credential("approve", filled)

    def ask(self, path, body=None):
        request = Request(API + path, None if body is None else json.dumps(body).encode(), {
            "Accept": "application/vnd.github+json", "X-GitHub-Api-Version": "2022-11-28", "User-Agent": "arclet-studio",
            "Authorization": "Bearer " + self.token, "Content-Type": "application/json"})
        try:
            with opener.open(request, timeout=20) as reply:
                return json.loads(reply.read(8 << 20))
        except HTTPError as exc:
            with exc:
                try:
                    said = json.loads(exc.read(65536))
                    text = " ".join([str(said.get("message"))] + [str(e.get("message")) for e in said.get("errors", [])
                                                                 if isinstance(e, dict) and e.get("message")])
                except (ValueError, AttributeError):
                    text = f"HTTP {exc.code}"
            if exc.code == 401:
                raise GitError("Sign in to GitHub again", "github") from None
            if exc.code in (403, 404):
                raise GitError(f"GitHub does not allow this: {text[:300]}", "github_rights") from None
            if exc.code == 422 and "already exists" in text:
                raise GitError("You have a repository with this name", "github_exists") from None
            raise GitError(f"GitHub: {text[:300]}") from None
        except (URLError, OSError, ValueError):
            raise GitError("GitHub does not answer", "offline") from None

    def owners(self):
        try:
            return [self.user["login"], *(row["login"] for row in self.ask("/user/orgs?per_page=100"))]
        except GitError:
            return [self.user["login"]]  # the sign-in may not cover organizations


def row(repository):
    return dict(name=repository["full_name"], url=repository["clone_url"], private=repository["private"],
                description=repository.get("description") or "", pushed=repository.get("pushed_at"))


def read(sign_in=False):
    """Who is signed in, and the repositories they can push to, the last changed first."""
    hub, rows = GitHub(sign_in), []
    for page in range(1, 6):
        found = hub.ask(f"/user/repos?sort=pushed&per_page=100&page={page}")
        rows += [row(r) for r in found if not r.get("archived") and (r.get("permissions") or {}).get("push")]
        if len(found) < 100:
            break
    user = hub.user
    return dict(login=user["login"], owners=hub.owners(), repositories=rows, identity=author(user))


def author(user):
    """The address GitHub gives everyone, so a commit does not publish the real one."""
    return dict(name=user.get("name") or user["login"], email=f"{user['id']}+{user['login']}@users.noreply.github.com")


def ready(root, user=None):
    """A repository with at least one commit, made by `user` when git knows no author."""
    if git.prefix(root) is None:
        git.init(root)
    if user and not git.identity(root):
        git.identity(root, **author(user))
    if not git.state(root)["commits"]:
        git.first(root)
    if git.busy(root):
        raise GitError("End the merge first")
    found = git.state(root)
    if not found["commits"] or not found["branch"]:
        raise GitError("Make a commit on a branch first" if found["identity"] else "Say who makes the commit first",
                       None if found["identity"] else "identity")
    return found


def publish(root, name, owner=None, private=True, description=""):
    """A new repository on GitHub with everything that is in commits."""
    if not isinstance(name, str) or not NAME.fullmatch(name) or name in (".", "..") or name.endswith(".git"):
        raise GitError("Use letters, digits, dots, - and _ in the name of the repository")
    if owner is not None and (not isinstance(owner, str) or not NAME.fullmatch(owner)) or type(private) is not bool or \
            not isinstance(description, str) or len(description) > 350 or not description.isprintable():
        raise GitError("Expected an owner, a description of one line and whether it is private")
    if git.prefix(root) is not None and git.remote(root):
        raise GitError("This project has a repository on a server already", "linked")
    hub = GitHub()
    ready(root, hub.user)
    own = owner is None or owner.lower() == hub.user["login"].lower()
    made = row(hub.ask("/user/repos" if own else f"/orgs/{quote(owner)}/repos",
                       dict(name=name, private=private, description=description)))
    git.remote(root, made["url"])
    git.push(root)  # when this fails, the project is linked and Push tries again
    return dict(repository=made["name"], url=made["url"])


def link(root, url, join=False):
    """Ties the project to a repository that exists. An empty one gets the commits at once."""
    git.address(url)
    found = ready(root)
    old, here = found["remote"], found["branch"]
    if old and old["name"] != "origin":
        raise GitError("This project has a repository on a server already", "linked")
    before = git.line(root, "remote", "get-url", "origin") if old else None

    def tie(address):
        if git.line(root, "remote"):
            git.run(root, "remote", "remove", "origin", read=False)
        if address:
            git.run(root, "remote", "add", "origin", address, read=False)
    tie(url)
    try:
        git.fetch(root)
        far = git.line(root, "for-each-ref", "--format=%(refname:lstrip=3)", "refs/remotes/origin").splitlines()
        if not far:
            git.push(root)
            return dict(pushed=True)
        try:
            git.run(root, "remote", "set-head", "origin", "--auto", read=False)
            main = git.line(root, "symbolic-ref", "--short", "refs/remotes/origin/HEAD").removeprefix("origin/")
        except GitError:
            main = far[0]
        there = here if here in far else main
        known = git.line(root, "merge-base", "HEAD", f"refs/remotes/origin/{there}", codes=(0, 1))
        if not known and not join:
            raise GitError("The repository has other files", "unrelated")
    except BaseException:
        tie(before)
        if before and found["upstream"]:
            git.fetch(root)
            git.run(root, "branch", f"--set-upstream-to={found['upstream']}", read=False)
        raise
    result = dict(pushed=False)
    if not known:
        result.update(git.merge(root, f"origin/{there}", unrelated=True))
    if there == here:
        git.run(root, "branch", f"--set-upstream-to=origin/{there}", read=False)
    return result
