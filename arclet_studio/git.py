"""Version control with the git program of this computer. Studio keeps no history of its own:
the project works the same in a terminal. Passwords and tokens stay with git and its helpers."""
import base64
import difflib
import json
import os
from pathlib import Path
import re
import subprocess
import tempfile

from . import platform_io
from .editor import encode

IGNORE = "/build/\n/dist/\n*.arc\n*.arcb\n__pycache__/\nnode_modules/\n.DS_Store\n"
# The same bytes on every system: an asset is known by its hash, and scenes keep small changes.
# Joined by lines, two objects of a scene can silently swap their values: Studio joins these files itself.
SCENES = "".join(f"{name} -merge\n" for name in ("*.scene.json", "*.prefab.json", "studio.json", "assets.json"))
ATTRIBUTES = "* text=auto eol=lf\n*.png binary\n*.wav binary\n" + SCENES
EMPTY = "4b825dc642cb6eb9a060e54bf8d69288fbee4904"  # the tree without files, in every repository
LIMIT = 1 << 20
FILES = 5000
MARK = 40
SECRET = re.compile(r"(?<=://)[^/\s@]+@")
MISSING = object()


class GitError(ValueError):
    def __init__(self, text, code=None):
        super().__init__(text)
        self.code = code


REASONS = (
    ("missing", r"could not read (Username|Password)|terminal prompts disabled|Authentication failed|Permission denied \(publickey"),
    ("host", r"Host key verification failed"),
    ("behind", r"\[rejected\]|non-fast-forward|fetch first"),
    ("offline", r"Could not resolve host|unable to access|Connection (refused|timed out|reset)|Could not read from remote"),
    ("overwrite", r"would be overwritten by|commit your changes or stash them"),
)


def clean(text):
    return SECRET.sub("", text)


def run(root, *args, data=None, codes=(0,), timeout=60, read=True, env=None):
    program = platform_io.git()
    if not program:
        raise GitError("Install git first", "none")
    env = dict(os.environ, **(env or {}), GIT_TERMINAL_PROMPT="0", GIT_LITERAL_PATHSPECS="1", GIT_EDITOR="true", LC_ALL="C.UTF-8",
               LANGUAGE="C", GIT_ALLOW_PROTOCOL="file:git:http:https:ssh")
    if read:
        env["GIT_OPTIONAL_LOCKS"] = "0"
    for name in ("GIT_DIR", "GIT_WORK_TREE", "GIT_INDEX_FILE"):
        env.pop(name, None)
    # Looking at a project must not start programs its configuration names.
    options = ["-c", "core.quotePath=false", "-c", "core.fsmonitor=false", "-c", "color.ui=false"]
    try:
        done = subprocess.run([program, *options, *args], cwd=root, env=env, timeout=timeout, capture_output=True,
                              **(dict(input=data) if data is not None else dict(stdin=subprocess.DEVNULL)),
                              **({"creationflags": subprocess.CREATE_NO_WINDOW} if os.name == "nt" else {}))
    except subprocess.TimeoutExpired:
        raise GitError("git does not answer", "slow") from None
    if done.returncode not in codes:
        text = clean((done.stderr or done.stdout).decode("utf-8", "replace")).strip()
        code = next((code for code, pattern in REASONS if re.search(pattern, text)), None)
        raise GitError(re.sub(r"^(fatal|error): ", "", text)[-600:] or f"git {args[0]} failed", code)
    return done.stdout


def line(root, *args, **options):
    return run(root, *args, **options).decode("utf-8", "replace").strip()


def paths_of(names):
    return b"\0".join(os.fsencode(n) for n in names)


def inside(root, path):
    """A path in the project, which may not exist now."""
    parts = path.split("/") if isinstance(path, str) else [""]
    if any(p in ("", ".", "..") or p.casefold() == ".git" or "\\" in p or "\0" in p for p in parts) or os.path.isabs(path):
        raise GitError("Expected a path in the project")
    file = root / path
    if not file.parent.resolve().is_relative_to(root.resolve()) or file.is_symlink():
        raise GitError("Expected a file of the project")
    return file


def prefix(root):
    """Where the project is in its repository, or None without one."""
    try:
        return line(root, "rev-parse", "--show-prefix")
    except GitError as error:
        if error.code == "none" or "not a git repository" not in str(error):
            raise
        return None


def busy(root):
    """What was begun and not finished: a merge that Studio can end, or something of the terminal."""
    for name, what in (("MERGE_HEAD", "merge"), ("rebase-merge", "rebase"), ("rebase-apply", "rebase"),
                       ("CHERRY_PICK_HEAD", "cherry-pick"), ("REVERT_HEAD", "revert")):
        if (root / line(root, "rev-parse", "--git-path", name)).exists():
            return what
    return None


def identity(root, name=None, email=None):
    """The author git knows. A new one goes to the settings of git for this person, never into the project."""
    if name is not None:
        for value in (name, email):
            if not isinstance(value, str) or not value.strip() or not value.isprintable() or re.search("[<>]", value):
                raise GitError("Expected a name and an email")
        for key, value in (("user.name", name), ("user.email", email)):
            run(root, "config", "--global", key, value.strip(), read=False)
    found = [line(root, "config", "--get", key, codes=(0, 1)) for key in ("user.name", "user.email")]
    return dict(name=found[0], email=found[1]) if all(found) else None


def state(root):
    if not platform_io.git():
        return dict(installed=False, repository=False)
    top = prefix(root)
    if top is None:
        return dict(installed=True, repository=False)
    result = dict(installed=True, repository=True, branch=None, upstream=None, ahead=0, behind=0, commits=True,
                  files=[], outside=0, busy=busy(root), identity=identity(root), remote=remote(root))
    items = iter(run(root, "status", "--porcelain=v2", "--branch", "-z", "--untracked-files=all").decode("utf-8", "surrogateescape").split("\0"))
    for item in items:
        if item.startswith("# "):
            key, _, value = item[2:].partition(" ")
            if key == "branch.head":
                result["branch"] = None if value == "(detached)" else value
            elif key == "branch.oid":
                result["commits"] = value != "(initial)"
            elif key == "branch.upstream":
                result["upstream"] = value
            elif key == "branch.ab":
                result["ahead"], result["behind"] = (abs(int(n)) for n in value.split())
            continue
        if not item:
            continue
        kind, old = item[0], None
        if kind == "?":
            path, status = item[2:], "added"
        elif kind == "u":
            path, status = item.split(" ", 10)[10], "conflict"
        elif kind in "12":
            fields = item.split(" ", 8 if kind == "1" else 9)
            path, letters = fields[-1], fields[1]
            if kind == "2":
                old, status = next(items), "renamed"
            else:
                status = ("deleted" if letters[1] == "D" or letters == "D." else "added" if letters[0] == "A" else "changed")
        else:
            continue
        if not path.startswith(top):
            result["outside"] += 1
            continue
        row = dict(path=path[len(top):], status=status)
        if old and old.startswith(top):
            row["old"] = old[len(top):]
        result["files"].append(row)
    result["files"].sort(key=lambda r: (r["status"] != "conflict", r["path"]))
    result["more"] = max(0, len(result["files"]) - FILES)
    del result["files"][FILES:]
    return result


def init(root):
    """A new repository with the project as it is now in the first commit, once git knows the author."""
    if prefix(root) is not None:
        raise GitError("This project is in a repository already")
    run(root, "init", "-q", "-b", "main", read=False)
    for name, text in ((".gitignore", IGNORE), (".gitattributes", ATTRIBUTES)):
        if not (root / name).exists():
            (root / name).write_text(text, encoding="utf-8", newline="\n")
    first(root)
    return state(root)


def first(root):
    if identity(root):
        run(root, "add", "-A", read=False)
        run(root, "commit", "-q", "-m", "First version", read=False)


def chosen(root, paths):
    """Rows of the state for the paths a person picked: nothing else may be touched."""
    if not isinstance(paths, list) or not paths:
        raise GitError("Choose files")
    known = {r["path"]: r for r in state(root)["files"]}
    if not all(isinstance(p, str) and p in known for p in paths):
        raise GitError("These files changed meanwhile. Look at the list again")
    return [known[p] for p in paths]


def commit(root, message, paths=None):
    if not isinstance(message, str) or not message.strip():
        raise GitError("Say what changed")
    if not identity(root):
        raise GitError("Say who makes the commit first", "identity")
    now = busy(root)
    if now not in (None, "merge"):
        raise GitError(f"Finish the {now} in the terminal first", "terminal")
    if now:
        # A merge is one commit of everything.
        found = state(root)
        if any(r["status"] == "conflict" for r in found["files"]):
            raise GitError("Solve the conflicts first", "conflicts")
        run(root, "add", "-A", ".", read=False)
        run(root, "commit", "-q", "-F", "-", data=message.strip().encode(), timeout=300, read=False)
    else:
        rows = chosen(root, paths)
        names = [r["path"] for r in rows]
        fresh = [r["path"] for r in rows if r["status"] == "added"]
        if fresh:
            add(root, fresh)
        names += [r["old"] for r in rows if "old" in r]
        with tempfile.NamedTemporaryFile(suffix=".arclet", delete=False) as note:
            note.write(message.strip().encode())
        try:
            run(root, "commit", "-q", "--only", "-F", note.name, "--pathspec-from-file=-", "--pathspec-file-nul",
                data=paths_of(names), timeout=300, read=False)
        finally:
            os.unlink(note.name)
    return state(root)


def add(root, names):
    run(root, "add", "-A", "--pathspec-from-file=-", "--pathspec-file-nul", data=paths_of(names), read=False)


def discard(root, paths):
    """The files as in the last commit. New files are deleted."""
    if busy(root):
        raise GitError("End the merge first")
    rows = chosen(root, paths)
    commits = state(root)["commits"]
    back = [r["path"] for r in rows if r["status"] in ("changed", "deleted")]
    back += [r["old"] for r in rows if "old" in r]
    gone = [r["path"] for r in rows if r["status"] in ("added", "renamed")]
    for name in gone:
        inside(root, name)
    if gone:
        run(root, "rm", "-q", "--cached", "--ignore-unmatch", "-f", "--pathspec-from-file=-", "--pathspec-file-nul",
            data=paths_of(gone), read=False)
        for name in gone:
            (root / name).unlink(missing_ok=True)
    if back and commits:
        run(root, "restore", "--source=HEAD", "--staged", "--worktree", "--pathspec-from-file=-", "--pathspec-file-nul",
            data=paths_of(back), read=False)
    return state(root)


# History

def object_id(value):
    if not isinstance(value, str) or not re.fullmatch("[0-9a-f]{7,64}", value):
        raise GitError("Expected a commit")
    return value


def log(root, path=None, skip=0, count=50):
    if type(skip) is not int or type(count) is not int or skip < 0 or not 1 <= count <= 200:
        raise GitError("Expected how many commits")
    if not state(root).get("commits"):
        return dict(commits=[], more=False)
    where = []
    if path is not None:
        inside(root, path)
        where = ["--follow", "--", path]
    elif prefix(root):
        where = ["--", "."]
    text = run(root, "log", "-z", "--format=%H%x1f%an%x1f%at%x1f%s%x1f%P%x1f%D", f"--skip={skip}",
               f"--max-count={count + 1}", *where).decode("utf-8", "replace")
    rows = []
    for item in filter(None, text.split("\0")):
        ident, author, when, subject, parents, names = item.lstrip("\n").split("\x1f")
        rows.append(dict(id=ident, author=author, time=int(when), subject=subject, merge=" " in parents,
                         names=[n.removeprefix("HEAD -> ") for n in names.split(", ") if n and n != "HEAD"]))
    return dict(commits=rows[:count], more=len(rows) > count)


def parent(root, ident):
    found = line(root, "rev-list", "--parents", "-n", "1", object_id(ident), "--").split()
    return found[1] if len(found) > 1 else EMPTY


def show(root, commit):
    """The files of the project one commit changed."""
    top = prefix(root)
    items = iter(run(root, "diff", "--no-ext-diff", "--name-status", "-z", "-M", parent(root, commit), commit, "--")
                 .decode("utf-8", "surrogateescape").split("\0"))
    rows = []
    for letter in items:
        if not letter:
            continue
        old = next(items) if letter[0] in "RC" else None
        path = next(items)
        if path.startswith(top) and len(rows) < FILES:
            row = dict(path=path[len(top):], status=dict(A="added", D="deleted", R="renamed", C="added").get(letter[0], "changed"))
            if old and letter[0] == "R" and old.startswith(top):
                row["old"] = old[len(top):]
            rows.append(row)
    return dict(files=rows, message=line(root, "log", "-1", "--format=%B", commit, "--"))


def blob(root, commit, path):
    """The bytes of a file in a commit, None when it has no such file."""
    name = f"{commit}:{prefix(root)}{path}"
    try:
        run(root, "cat-file", "-e", name)
    except GitError:
        return None
    return run(root, "cat-file", "blob", name)


def compare(root, path, commit=None, old=None):
    """What changed in one file: since the last commit, or in `commit`."""
    file = inside(root, path)
    before = old or path
    inside(root, before)
    if commit is None:
        first = blob(root, "HEAD", before) if state(root)["commits"] else None
        second = file.read_bytes() if file.is_file() else None
    else:
        first, second = blob(root, parent(root, commit), before), blob(root, object_id(commit), path)
    return difference(path, first, second)


def as_text(data):
    if data is None:
        return ""
    if b"\0" in data[:8000]:
        return None
    try:
        return data.decode("utf-8").replace("\r\n", "\n")
    except UnicodeDecodeError:
        return None


def difference(path, first, second):
    result = dict(path=path, kind="file", sizes=[None if d is None else len(d) for d in (first, second)])
    if max(len(first or b""), len(second or b"")) > LIMIT:
        return result
    if path.lower().endswith(".png"):
        return dict(result, kind="image", images=[d and base64.b64encode(d).decode() for d in (first, second)])
    words = as_text(first), as_text(second)
    if None in words:
        return result
    result.update(kind="text", rows=rows(*words))
    if path.endswith(".json"):
        try:
            docs = [MISSING if d is None else json.loads(d) for d in (first, second)]
            result["changes"] = list(changes(*docs, []))[:500]
        except ValueError:
            pass  # broken JSON is still text
    return result


def rows(first, second):
    """Lines as [mark, old number, new number, text]; a gap is one row ["~"]."""
    a, b, out = first.splitlines(), second.splitlines(), []
    for group in difflib.SequenceMatcher(None, a, b, autojunk=len(a) + len(b) > 4000).get_grouped_opcodes(3):
        if out or group[0][1]:
            out.append(["~"])
        for tag, i, i2, j, j2 in group:
            if tag == "equal":
                out += [[" ", i + n + 1, j + n + 1, a[i + n][:2000]] for n in range(i2 - i)]
            else:
                out += [["-", n + 1, None, a[n][:2000]] for n in range(i, i2)]
                out += [["+", None, n + 1, b[n][:2000]] for n in range(j, j2)]
        if len(out) > 5000:
            return [*out[:5000], ["~"]]
    return out


def restore(root, path, commit):
    """One file as it was in a commit. The change waits for the next commit like any other."""
    file, data = inside(root, path), blob(root, object_id(commit), path)
    if data is None:
        raise GitError("This commit has no such file")
    put(file, data)
    return state(root)


def put(file, data):
    file.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(dir=file.parent, prefix=".arclet-", delete=False) as out:
        temp = Path(out.name)
        out.write(data)
    try:
        temp.chmod(file.stat().st_mode & 0o777 if file.exists() else 0o644)
        temp.replace(file)
    finally:
        temp.unlink(missing_ok=True)


# Branches and other computers

def branches(root):
    names = lambda kind: [n for n in line(root, "for-each-ref", "--sort=-committerdate", "--format=%(refname:short) %(symref)",
                                          f"refs/{kind}").splitlines()]
    local = [n.strip() for n in names("heads")]
    far = [n.strip() for n in names("remotes") if " " not in n.strip()]
    return dict(local=local, remote=[n for n in far if n.split("/", 1)[-1] not in local])


def switch(root, name, create=False):
    if busy(root):
        raise GitError("End the merge first")
    if not isinstance(name, str) or name.startswith("-"):
        raise GitError("Expected the name of a branch")
    if create:
        try:
            run(root, "check-ref-format", "--branch", name)
        except GitError:
            raise GitError("This cannot be the name of a branch") from None
        run(root, "switch", "-q", "-c", name, read=False)
    else:
        known = branches(root)
        if name not in known["local"] + known["remote"]:
            raise GitError("No such branch")
        run(root, "switch", "-q", *(["--track"] if name in known["remote"] else []), name, read=False)
    return state(root)


def remote(root, url=None):
    if url is not None:
        address(url)
        run(root, "remote", *(["set-url"] if remote(root) else ["add"]), "origin", url, read=False)
    names = line(root, "remote").splitlines()
    name = "origin" if "origin" in names else next(iter(names), None)
    return name and dict(name=name, url=clean(line(root, "remote", "get-url", name)))


def address(url):
    if (not isinstance(url, str) or not url.isprintable() or url.startswith("-") or "::" in url
            or not re.fullmatch(r"(https?|ssh|git|file)://\S+|[\w.-]+@[\w.-]+:\S+|/.+|[A-Za-z]:[\\/].+", url)):
        raise GitError("Expected the address of a repository")
    if re.match(r"https?://[^/]*:[^/]*@", url):
        raise GitError("Leave the password out of the address: git asks for it itself")
    return url


def fetch(root):
    run(root, "fetch", "--prune", timeout=600, read=False)
    return {}


def pull(root):
    found = state(root)
    if found["busy"]:
        raise GitError("End the merge first")
    if not found["upstream"]:
        raise GitError("This branch is not on the server yet. Push it first", "upstream")
    if not identity(root):
        raise GitError("Say who makes the commit first", "identity")
    fetch(root)
    return merge(root, "@{upstream}")


def push(root):
    found = state(root)
    if not found["branch"] or not found["commits"]:
        raise GitError("Make a commit on a branch first")
    if not found["remote"]:
        raise GitError("Say where the repository is first", "remote")
    run(root, "push", *([] if found["upstream"] else ["--set-upstream", found["remote"]["name"], "HEAD"]), timeout=1800, read=False)
    return {}


def clone(url, folder):
    """The folder appears when all of it is here."""
    target = Path(folder)
    if not target.is_absolute() or not target.parent.is_dir() or target.exists():
        raise GitError("Choose a new folder in an existing one")
    address(url)
    with tempfile.TemporaryDirectory(dir=target.parent, prefix=".arclet-new-", ignore_cleanup_errors=True) as work:
        made = Path(work) / target.name
        run(work, "clone", "-q", "--", url, str(made), timeout=3600, read=False)
        made.rename(target)
    return dict(path=str(target), game=(target / "game.json").is_file())


# Merging

def merge(root, name, unrelated=False):
    """Joins another branch. Scenes are joined by their objects; what is left waits for a person."""
    known = branches(root)
    if name != "@{upstream}" and not unrelated and name not in known["local"] + known["remote"]:
        raise GitError("No such branch")
    if busy(root):
        raise GitError("End the merge first")
    with tempfile.TemporaryDirectory() as work:
        rules = Path(work) / "attributes"
        rules.write_text(SCENES, encoding="utf-8")
        try:
            run(root, "-c", f"core.attributesFile={rules.as_posix()}", "merge", "-q", "--no-edit",
                *(["--allow-unrelated-histories"] if unrelated else []), name, timeout=300, read=False)
        except GitError:
            if busy(root) != "merge":
                raise
    if busy(root) == "merge":
        for row in state(root)["files"]:
            if row["status"] == "conflict":
                solved = Conflict(root, row["path"])
                if not solved.parts:
                    solved.save([])
        if not any(r["status"] == "conflict" for r in state(root)["files"]) and not state(root)["outside"]:
            run(root, "commit", "-q", "--no-edit", timeout=300, read=False)
    return dict(conflicts=sum(r["status"] == "conflict" for r in state(root)["files"]))


def abort(root):
    if busy(root) != "merge":
        raise GitError("There is no merge to end")
    run(root, "merge", "--abort", read=False)
    return state(root)


def conflict(root, path):
    return dict(path=path, parts=Conflict(root, path).parts)


def resolve(root, path, picks):
    Conflict(root, path).save(picks)
    return state(root)


class Conflict:
    """The places where both sides changed the same thing, each with the two versions."""

    def __init__(self, root, path):
        self.root, self.path = root, path
        inside(root, path)
        found = {}
        for item in run(root, "ls-files", "-u", "-z", "--", path).decode("utf-8", "surrogateescape").split("\0"):
            if item:
                head, _ = item.split("\t", 1)
                found[head.split()[2]] = run(root, "cat-file", "blob", head.split()[1])
        if not found:
            raise GitError("This file has no conflict")
        self.sides = [found.get(n) for n in "123"]
        self.how, self.parts = self._whole, []
        base, mine, theirs = self.sides
        if mine is not None and theirs is not None and max(map(len, (mine, theirs))) <= LIMIT:
            if path.endswith(".json"):
                try:
                    self.docs = [MISSING if d is None else json.loads(d) for d in self.sides]
                    self.how = self._json
                except ValueError:
                    pass
            if self.how == self._whole and None not in map(as_text, self.sides):
                self.how = self._text
        self.how(None)

    def _pick(self, picks, where, mine, theirs, both=False):
        """The first pass lists the parts, the second takes the answers in the same order."""
        if picks is None:
            limit = lambda v: None if v is MISSING else v if isinstance(v, str) else json.dumps(v, ensure_ascii=False)
            self.parts.append(dict(where=where, mine=(limit(mine) or "")[:20000] if mine is not MISSING else None,
                                   theirs=(limit(theirs) or "")[:20000] if theirs is not MISSING else None, both=both))
            return "mine"
        return picks.pop(0)

    def _whole(self, picks):
        _, mine, theirs = self.sides
        size = lambda d: MISSING if d is None else f"{len(d)} B"
        return mine if self._pick(picks, [], size(mine), size(theirs)) == "mine" else theirs

    def _json(self, picks):
        value = self._join(*self.docs, [], picks)
        return None if value is MISSING else encode(value).encode()

    def _join(self, base, mine, theirs, where, picks):
        if mine == theirs or theirs == base:
            return mine
        if mine == base:
            return theirs
        both = [mine, theirs] if base is MISSING else [base, mine, theirs]
        down = lambda b, m, t, step: self._join(b, m, t, [*where, step] if step else where, picks)
        if all(isinstance(v, dict) for v in both):
            base = {} if base is MISSING else base
            out = {}
            for key in [*mine, *(k for k in theirs if k not in mine)]:
                value = down(*(d.get(key, MISSING) for d in (base, mine, theirs)), "" if key in PLAIN else key)
                if value is not MISSING:
                    out[key] = value
            return out
        key = named(both)
        if key:
            items = [{v[key]: v for v in side} for side in ([] if base is MISSING else base, mine, theirs)]
            out = []
            for ident in order(*(list(i) for i in items)):
                some = next(i[ident] for i in items[1:] + items[:1] if ident in i)
                value = down(*(i.get(ident, MISSING) for i in items), title(some))
                if value is not MISSING:
                    out.append(value)
            return out
        if where and where[-1] == "rows" and base is not MISSING:
            tiles = self._tiles(base, mine, theirs, where, picks)
            if tiles is not None:
                return tiles
        return mine if self._pick(picks, where, mine, theirs) == "mine" else theirs

    def _tiles(self, base, mine, theirs, where, picks):
        """A level painted by both: cell by cell, and one answer for the cells both painted."""
        from . import components
        try:
            grids = [components.cells(side) for side in (base, mine, theirs)]
        except (ValueError, AttributeError, TypeError):
            return None
        height, width = max(map(len, grids)), max(len(g[0]) for g in grids)
        cell = lambda g, x, y: g[y][x] if y < len(g) and x < len(g[0]) else -1
        cells = [[tuple(cell(g, x, y) for g in grids) for x in range(width)] for y in range(height)]
        clash = [(x, y) for y in range(height) for x in range(width) if (c := cells[y][x])[1] != c[2] and c[0] not in c[1:]]
        pick = "mine"
        if clash:
            words = lambda side: ", ".join(f"{x}:{y}={cells[y][x][side]}" for x, y in clash[:40]) + ("…" if len(clash) > 40 else "")
            pick = self._pick(picks, [*where, f"{len(clash)}"], words(1), words(2))
        take = lambda c: c[1] if c[1] != c[0] and (c[2] == c[0] or c[1] == c[2] or pick == "mine") else c[2]
        return components.text([[take(c) for c in row] for row in cells])

    def _text(self, picks):
        with tempfile.TemporaryDirectory() as work:
            files = [Path(work) / name for name in ("mine", "base", "theirs")]
            for file, data in zip(files, (self.sides[1], self.sides[0] or b"", self.sides[2])):
                file.write_bytes(data)
            text = run(self.root, "merge-file", "-p", "--diff3", f"--marker-size={MARK}", *map(str, files), codes=range(128))
        out, sides, at = b"", None, 0
        marks = [bytes([c]) * MARK for c in b"<|=>"]
        for row in text.splitlines(keepends=True):
            if row.startswith(marks[0]):
                sides, side = {0: b"", 2: b""}, 0
            elif sides is not None and row.startswith(marks[1]):
                side = 1
            elif sides is not None and row.startswith(marks[2]):
                side = 2
            elif sides is not None and row.startswith(marks[3]):
                pick = self._pick(picks, [str(out.count(b"\n") + 1)], sides[0].decode(), sides[2].decode(), both=True)
                out += dict(mine=sides[0], theirs=sides[2], both=sides[0] + sides[2])[pick]
                sides = None
            elif sides is None:
                out += row
            elif side != 1:
                sides[side] += row
        return out

    def save(self, picks):
        allowed = [("mine", "theirs", "both") if p["both"] else ("mine", "theirs") for p in self.parts]
        if not isinstance(picks, list) or len(picks) != len(allowed) or any(p not in a for p, a in zip(picks, allowed)):
            raise GitError("Choose a side for every part")
        data, file = self.how(list(picks)), inside(self.root, self.path)
        if data is None:
            run(self.root, "rm", "-q", "-f", "--ignore-unmatch", "--", self.path, read=False)
            file.unlink(missing_ok=True)
        else:
            put(file, data)
            add(self.root, [self.path])


PLAIN = {"objects", "components", "values"}  # these say nothing to a person


def named(sides):
    """How the items of lists are told apart: by "id", or by "name" as in assets.json."""
    if not all(isinstance(s, list) and all(isinstance(v, dict) for v in s) for s in sides) or not any(sides):
        return None
    for key in ("id", "name"):
        ids = [[v.get(key) for v in side] for side in sides]
        if all(all(isinstance(i, str) for i in side) and len(set(side)) == len(side) for side in ids):
            return key
    return None


def title(item):
    return str(item.get("name") or item.get("type") or item.get("id"))


def order(base, mine, theirs):
    """The order of the side that moved things, with what the other side added after the same neighbour."""
    shared = set(base) & set(mine) & set(theirs)
    moved = [i for i in mine if i in shared] != [i for i in base if i in shared]
    frame, other = (mine, theirs) if moved else (theirs, mine)
    out = list(frame)
    for at, ident in enumerate(other):
        if ident not in out:
            before = next((i for i in reversed(other[:at]) if i in out), None)
            out.insert(out.index(before) + 1 if before is not None else 0, ident)
    return out


def changes(first, second, where):
    """The same for people: which object, which field, what it was and what it is."""
    if first == second:
        return
    known = [v for v in (first, second) if v is not MISSING]
    if len(known) == 2 and all(isinstance(v, dict) for v in known):
        for key in [*second, *(k for k in first if k not in second)]:
            yield from changes(first.get(key, MISSING), second.get(key, MISSING), where if key in PLAIN else [*where, key])
        return
    key = named(known) if len(known) == 2 else None
    if key:
        items = [{v[key]: v for v in side} for side in known]
        for ident in [*items[1], *(i for i in items[0] if i not in items[1])]:
            row = [i.get(ident, MISSING) for i in items]
            yield from changes(*row, [*where, title(row[1] if row[1] is not MISSING else row[0])])
        if [i for i in items[0] if i in items[1]] != [i for i in items[1] if i in items[0]]:
            yield dict(where=where, change="order")
        return
    short = lambda v: None if v is MISSING else (v if isinstance(v, str) else json.dumps(v, ensure_ascii=False))[:300]
    whole = any(isinstance(v, dict) for v in known)
    yield dict(where=where, change="added" if first is MISSING else "removed" if second is MISSING else "changed",
               **({} if whole else dict(before=short(first), after=short(second))))
