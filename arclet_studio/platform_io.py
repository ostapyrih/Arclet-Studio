"""OS adapters for Core workers, QEMU UART, terminal and session transport."""
import contextlib
import os
import signal
import socket
import ssl
import subprocess
import sys
import time
import urllib.request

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
    """Every download of this process also trusts the public root certificates Studio brings.

    A new Windows fetches a root only when one of its own programs needs it, so Python there
    refuses sites that open in the browser."""
    context = ssl.create_default_context()
    context.load_verify_locations(certifi.where())
    urllib.request.install_opener(urllib.request.build_opener(urllib.request.HTTPSHandler(context=context)))


@contextlib.contextmanager
def snapshots(folder):
    """Yields take(write, size): `write` gets a file name for another program and take returns its bytes.

    On Windows the name is a pipe. A real file would be written, and scanned by the antivirus,
    for every picture of a console, and the console stands still meanwhile."""
    if not WINDOWS:
        path = os.path.join(folder, "pixels")

        def take(write, size):
            write(path)
            with open(path, "rb") as file:
                return file.read(size)

        yield take
        return
    import _winapi
    import itertools
    import secrets
    name, numbers = rf"\\.\pipe\arclet-{secrets.token_hex(8)}-", itertools.count()

    def take(write, size):
        path = name + str(next(numbers))
        # Room for all of it, so the writer never waits for this side. Only this computer, once.
        pipe = _winapi.CreateNamedPipe(path, 0x1 | 0x80000, 0x8, 1, size, size, 0, 0)
        try:
            write(path)
            data = bytearray()
            while len(data) < size:
                try:
                    part, _ = _winapi.ReadFile(pipe, size - len(data))
                except BrokenPipeError:
                    break
                if not part:
                    break
                data += part
            return bytes(data)
        finally:
            _winapi.CloseHandle(pipe)

    yield take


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
