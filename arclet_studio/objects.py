"""Compiled files kept between builds. An object is used again only when everything it came from is the same.

Imported by the simulator build, and run as a launcher in front of the compiler by the SDK:
python objects.py g++ ... -c game.cpp -o game.o. Files are compared by their content, never by time."""
import contextlib
import functools
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
import time

FORMAT = 1
LIMIT = 1 << 30
HEADERS = {".h", ".hh", ".hpp", ".hxx", ".inc", ".inl", ".ipp", ".def", ".tpp"}
# These read something the compiler does not name as a dependency, or change with the clock.
UNTRACKED = re.compile(rb"__DATE__|__TIME__|__TIMESTAMP__|\.incbin|#\s*embed")
VARIABLES = ("CPATH", "C_INCLUDE_PATH", "CPLUS_INCLUDE_PATH", "GCC_EXEC_PREFIX", "COMPILER_PATH",
             "SOURCE_DATE_EPOCH", "SDKROOT", "MACOSX_DEPLOYMENT_TARGET", "LANG", "LC_ALL")


def digest(*parts):
    return hashlib.sha256(json.dumps(parts).encode("utf-8", "surrogateescape")).hexdigest()


@functools.lru_cache(None)
def content(path):
    """The hash of a file and whether the compiler can be trusted to name all it reads."""
    data = Path(path).read_bytes()
    return hashlib.sha256(data).hexdigest(), not UNTRACKED.search(data)


@functools.lru_cache(None)
def headers(folder):
    """Names only: a new header may hide another one that was used before."""
    found = []
    for path, folders, files in os.walk(folder):
        folders[:] = [f for f in folders if not f.startswith(".") and f not in ("build", "node_modules")]
        found += [os.path.relpath(os.path.join(path, f), folder) for f in files if os.path.splitext(f)[1].lower() in HEADERS]
    return sorted(found)


@functools.lru_cache(None)
def compiler(name):
    path = os.path.realpath(shutil.which(name) or name)
    info = os.stat(path)
    # On a Mac the program is a stand-in for the one from Xcode.
    version = subprocess.check_output([name, "--version"], text=True) if sys.platform == "darwin" else ""
    return [path, info.st_size, info.st_mtime_ns, version]


def dependencies(rule):
    """The file names in a rule for make. On Windows the compiler writes them in the system's code page."""
    try:
        text = rule.decode()
    except UnicodeDecodeError:
        text = rule.decode("mbcs" if os.name == "nt" else "utf-8", "strict" if os.name == "nt" else "surrogateescape")
    names = re.findall(r"(?:\\[ #]|\$\$|\S)+", text.replace("\\\r\n", " ").replace("\\\n", " ").split(": ", 1)[1])
    return [re.sub(r"\\([ #])", r"\1", name).replace("$$", "$") for name in names]


class Cache:
    def __init__(self, folder, build):
        self.folder, self.build = Path(folder), str(build)

    def _short(self, text):
        return text.replace(self.build, "@build@")

    def _long(self, text):
        return text.replace("@build@", self.build)

    def _write(self, path, data):
        path.parent.mkdir(parents=True, exist_ok=True)
        handle, name = tempfile.mkstemp(prefix=".new-", dir=path.parent)
        try:
            with os.fdopen(handle, "wb") as out:
                out.write(data)
            os.replace(name, path)
        except BaseException:
            Path(name).unlink(missing_ok=True)
            raise

    def _records(self, path):
        try:
            rows = json.loads(path.read_bytes())
            return rows if isinstance(rows, list) else []
        except (OSError, ValueError):
            return []

    def _same(self, row):
        try:
            return all(content(self._long(name))[0] == known for name, known in row["files"])
        except OSError:
            return False

    def compile(self, command, env=None):
        """Runs or replaces one `compiler ... -c source -o object`. Returns the exit code and the messages."""
        source, target = (command[command.index(flag) + 1] for flag in ("-c", "-o"))
        arguments = [self._short(a) for a in command[1:] if a != target]
        folders = [a[2:] for a in command if a.startswith("-I") and len(a) > 2]
        key = digest(FORMAT, compiler(command[0]), arguments, self._short(os.getcwd()), [headers(f) for f in folders],
                     headers(os.path.dirname(os.path.abspath(source))), {v: os.environ.get(v) for v in VARIABLES})
        index = self.folder / key[:2] / (key + ".json")
        rows = self._records(index)
        with contextlib.suppress(OSError, KeyError, TypeError, ValueError):
            for row in rows:
                if not self._same(row):
                    continue
                kept = index.with_name(row["object"] + ".o")
                data = kept.read_bytes()
                if hashlib.sha256(data).hexdigest() != row["sha256"]:
                    continue
                Path(target).write_bytes(data)
                for used in (index, kept):
                    os.utime(used)
                return 0, self._long(row["output"])
        listing = target + ".d"
        done = subprocess.run([*command, "-MMD", "-MF", listing, "-MT", "x"], stdin=subprocess.DEVNULL, env=env,
                              stdout=subprocess.PIPE, stderr=subprocess.STDOUT, encoding="utf-8", errors="replace")
        if done.returncode == 0:
            # Without a place to keep it, a build is only slower.
            with contextlib.suppress(OSError, IndexError, UnicodeError):
                names = [os.path.abspath(n) for n in dependencies(Path(listing).read_bytes())]
                known = [content(n) for n in names]
                if all(tracked for _, tracked in known):
                    data = Path(target).read_bytes()
                    files = [[self._short(n), sha] for n, (sha, _) in zip(names, known)]
                    row = dict(files=files, object=digest(key, files), sha256=hashlib.sha256(data).hexdigest(),
                               output=self._short(done.stdout))
                    self._write(index.with_name(row["object"] + ".o"), data)
                    rows = [r for r in rows if r.get("object") != row["object"]]
                    self._write(index, json.dumps([row, *rows][:8]).encode())
        return done.returncode, done.stdout


def _files(folder):
    for path in Path(folder).glob("*/*"):
        with contextlib.suppress(OSError):
            info = path.stat()
            yield path, info.st_size, info.st_mtime


def size(folder):
    return sum(row[1] for row in _files(folder))


def trim(folder, limit=LIMIT):
    """Removes what was not used for the longest time, and leftovers of builds that were stopped."""
    rows, now = [], time.time()
    for path, length, used in _files(folder):
        if path.name.startswith(".new-"):
            if now - used > 3600:
                with contextlib.suppress(OSError):
                    path.unlink()
        else:
            rows.append((used, length, path))
    total = sum(row[1] for row in rows)
    if total <= limit:
        return
    for _, length, path in sorted(rows, key=lambda row: row[0]):
        with contextlib.suppress(OSError):
            path.unlink()
            total -= length
        if total <= limit * 3 // 4:
            return


def clear(folder):
    """A build that runs now goes on: it compiles what it does not find."""
    for path, *_ in list(_files(folder)):
        with contextlib.suppress(OSError):
            path.unlink()


def main():
    code, output = Cache(os.environ["ARCLET_OBJECTS"], os.environ["ARCLET_BUILD_DIR"]).compile(sys.argv[1:])
    sys.stderr.buffer.write(output.encode("utf-8", "replace"))
    return code


if __name__ == "__main__":
    sys.exit(main())
