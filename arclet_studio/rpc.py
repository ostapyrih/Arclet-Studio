"""Line-delimited JSON-RPC 2.0 for trusted local clients."""
import argparse
import inspect
import json
import math
import signal
import subprocess
import threading

from . import platform_io
from .core import Core, Busy


def error(code, message, ident=None):
    return dict(jsonrpc="2.0", id=ident, error=dict(code=code, message=message))


def dispatch(methods, request):
    if not isinstance(request, dict):
        return error(-32600, "Invalid Request")
    ident = request.get("id")
    method = request.get("method")
    if (request.get("jsonrpc") != "2.0" or not isinstance(method, str)
            or type(ident) not in (str, int, float, type(None))):
        return error(-32600, "Invalid Request")
    params = request.get("params", {})
    try:
        if method not in methods:
            result = error(-32601, "Method not found", ident)
        else:
            func = methods[method]
            if isinstance(params, dict):
                args = inspect.signature(func).bind(**params)
            elif isinstance(params, list):
                args = inspect.signature(func).bind(*params)
            else:
                raise TypeError
            result = dict(jsonrpc="2.0", id=ident, result=func(*args.args, **args.kwargs))
    except Busy as exc:
        result = error(-32001, str(exc), ident)
    except (TypeError, AttributeError):
        result = error(-32602, "Invalid params", ident)
    except (OSError, ValueError, subprocess.SubprocessError) as exc:
        result = error(-32000, str(exc), ident)
    except Exception:
        result = error(-32603, "Internal error", ident)
    return result if "id" in request else None


def handle(methods, line):
    try:
        request = json.loads(line, parse_constant=reject_constant, parse_float=finite)
    except (ValueError, RecursionError):
        return error(-32700, "Parse error")
    if isinstance(request, list):
        if not request:
            return error(-32600, "Invalid Request")
        return [r for q in request if (r := dispatch(methods, q)) is not None] or None
    return dispatch(methods, request)


def finite(value):
    number = float(value)
    if not math.isfinite(number):
        raise ValueError(value)
    return number


def reject_constant(value):
    raise ValueError(value)


def serve(argv):
    parser = argparse.ArgumentParser(prog="arclet-studio serve")
    parser.add_argument("--stdio", action="store_true", required=True)
    parser.parse_args(argv)
    lock = threading.Lock()

    def send(message):
        with lock:
            print(json.dumps(message, allow_nan=False), flush=True)

    def notify(data):
        send(dict(jsonrpc="2.0", method="studio.event", params=data))
        core.agents.event(data)

    source = platform_io.private_input()
    core = Core(notify)
    # A desktop launcher may terminate the entire foreground process group.
    # Run the same cleanup as EOF before exiting the server.
    previous = signal.signal(signal.SIGTERM, signal.default_int_handler)
    try:
        for line in source:
            with core.gate:
                reply = handle(core.methods(), line)
            if reply is not None:
                send(reply)
    finally:
        signal.signal(signal.SIGTERM, previous)
        core.close()
    return 0
