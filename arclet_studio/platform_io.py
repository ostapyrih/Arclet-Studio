"""OS adapters for Core workers, QEMU UART, terminal and session transport."""
import contextlib
import os
import shutil
import signal
import socket
import subprocess
import sys
import time

import certifi

WINDOWS = os.name == "nt"
EXE = ".exe" if WINDOWS else ""


def pipe_read(pipe, size, timeout):
    """Return None on timeout, empty bytes at EOF. Windows select accepts sockets only."""
    fd = pipe.fileno()
    if WINDOWS:
        import ctypes
        import msvcrt
        from ctypes import wintypes
        peek = ctypes.WinDLL("kernel32", use_last_error=True).PeekNamedPipe
        handle = wintypes.HANDLE(msvcrt.get_osfhandle(fd))
        available = wintypes.DWORD()
        deadline = time.monotonic() + timeout
        while True:
            if not peek(handle, None, 0, None, ctypes.byref(available), None):
                if ctypes.get_last_error() in (109, 232, 233):
                    return b""
                raise ctypes.WinError(ctypes.get_last_error())
            if available.value:
                break
            if time.monotonic() >= deadline:
                return None
            time.sleep(.005)
    else:
        import select
        if not select.select([pipe], [], [], timeout)[0]:
            return None
    return os.read(fd, size)


def keyboard(stack):
    if not sys.stdin.isatty():
        return lambda: None
    if WINDOWS:
        import msvcrt
        return lambda: msvcrt.getch() if msvcrt.kbhit() else None
    import termios
    import tty
    stack.callback(termios.tcsetattr, sys.stdin, termios.TCSADRAIN, termios.tcgetattr(sys.stdin))
    tty.setcbreak(sys.stdin)
    return lambda: pipe_read(sys.stdin, 1, 0)


def trust_the_web():
    """This process and its children also trust the public root certificates Studio brings.

    A new Windows fetches a root only when one of its own programs needs it, so Python there
    refuses sites that open in the browser. OpenSSL reads this file in addition to the Windows store."""
    if WINDOWS:
        os.environ.setdefault("SSL_CERT_FILE", certifi.where())


def registry(root, key, name):
    import winreg
    try:
        with winreg.OpenKey(getattr(winreg, root), key) as opened:
            return os.path.expandvars(str(winreg.QueryValueEx(opened, name)[0]))
    except OSError:
        return ""


def developer_tools():
    """Whether Apple's Command Line Tools are here. Without them git and c++ in /usr/bin
    exist, but only open a window that offers to install the tools."""
    return subprocess.run(["/usr/bin/xcode-select", "-p"], capture_output=True).returncode == 0


def which(name):
    found = shutil.which(name)
    if sys.platform == "darwin" and found and found.startswith("/usr/bin/") and not developer_tools():
        return None
    return found


def add_mac_paths():
    """A program started from Finder does not get the PATH of the terminal, so Homebrew is missing."""
    if sys.platform == "darwin":
        path = os.environ.get("PATH", "").split(os.pathsep)
        os.environ["PATH"] = os.pathsep.join(
            [*filter(None, path), *(p for p in ("/opt/homebrew/bin", "/usr/local/bin") if p not in path)])


def git():
    """The git program. On Windows a program keeps the PATH it was started with, so a git installed
    since, by winget for example, is looked up where Windows and its installer wrote it down."""
    found = which("git")
    if found or not WINDOWS:
        return found
    paths = [registry("HKEY_LOCAL_MACHINE", r"SYSTEM\CurrentControlSet\Control\Session Manager\Environment", "Path"),
             registry("HKEY_CURRENT_USER", "Environment", "Path")]
    for root in ("HKEY_LOCAL_MACHINE", "HKEY_CURRENT_USER"):
        if folder := registry(root, r"SOFTWARE\GitForWindows", "InstallPath"):
            paths.append(os.path.join(folder, "cmd"))
    for name, rest in (("ProgramFiles", r"Git\cmd"), ("LOCALAPPDATA", r"Programs\Git\cmd"),
                       ("LOCALAPPDATA", r"Microsoft\WinGet\Links")):
        if os.environ.get(name):
            paths.append(os.path.join(os.environ[name], rest))
    return shutil.which("git", path=os.pathsep.join(p for p in paths if p))


def lock_flash(file):
    """The OS releases the exclusive lock when the file is closed."""
    if WINDOWS:
        import msvcrt
        file.seek(0)
        try:
            msvcrt.locking(file.fileno(), msvcrt.LK_NBLCK, 1)
        except PermissionError as exc:
            raise BlockingIOError from exc
    else:
        import fcntl
        fcntl.flock(file, fcntl.LOCK_EX | fcntl.LOCK_NB)


def child_fds(fds):
    if not fds:
        return {}
    if WINDOWS:
        raise ValueError("The SDL QEMU panel needs POSIX file descriptors. Use --headless.")
    return {"pass_fds": tuple(fds)}


def panel_pair():
    if WINDOWS:
        raise ValueError("The SDL QEMU panel is unavailable on Windows. Use --headless.")
    return socket.socketpair()


@contextlib.contextmanager
def session_pair():
    """Only the simulator inherits the connected session socket."""
    if not WINDOWS:
        parent, child = socket.socketpair(type=socket.SOCK_DGRAM)
        with parent, child:
            yield parent, child, child_fds([child.fileno()])
        return
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as parent, \
            socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as child:
        for endpoint in (parent, child):
            endpoint.bind(("127.0.0.1", 0))
        parent.connect(child.getsockname())
        child.connect(parent.getsockname())
        child.setblocking(False)
        child.set_inheritable(True)
        info = subprocess.STARTUPINFO()
        info.lpAttributeList = {"handle_list": [child.fileno()]}
        yield parent, child, {"startupinfo": info}


def worker_options():
    if WINDOWS:
        return {"creationflags": subprocess.CREATE_NEW_PROCESS_GROUP}
    return {"start_new_session": True}


def stop_worker(proc):
    if WINDOWS:
        # EOF lets the worker exit its simulation or serial context cleanly.
        proc.stdin.close()
    else:
        with contextlib.suppress(ProcessLookupError):
            os.killpg(proc.pid, signal.SIGINT)
    try:
        proc.wait(timeout=3)
    except subprocess.TimeoutExpired:
        if WINDOWS:
            # Compilation can be blocking. Terminate descendants as well.
            subprocess.run(["taskkill.exe", "/T", "/F", "/PID", str(proc.pid)],
                           stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            if proc.poll() is None:
                proc.kill()
        else:
            with contextlib.suppress(ProcessLookupError):
                os.killpg(proc.pid, signal.SIGKILL)


def private_input():
    """The protocol stream of a server, out of reach of the processes it starts.

    On Windows a child that inherits the pipe hangs at its start while a thread of
    the server waits for the next line of it."""
    stream = os.fdopen(os.dup(0), "rb")
    empty = os.open(os.devnull, os.O_RDONLY)
    os.dup2(empty, 0)
    os.close(empty)
    return stream
