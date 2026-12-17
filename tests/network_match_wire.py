"""Opt-in Studio socket bridge against a disposable Arclet Network loopback.

The Network fixture passes a device key and paired token on stdin. The child
uses only a Unix socket to send the same control frames as a native SDK game.
This validates session and RPC wire routing, not UDP game-play performance.
"""
import json
import os
import re
import socket
import struct
import sys
from pathlib import Path

if sys.argv[1:] == ["game"]:
    FD = int(os.environ["ARCLET_SESSION_FD"])
    with socket.socket(fileno=FD) as link:
        link.settimeout(4)
        def op(action, mode=0, code=b"", method=b"", payload=b""):
            data = struct.pack("<I4B13s25s25s21s", 0, action, 4, 3, mode,
                               code, method, b"", b"")
            link.send(data+payload)
            response = link.recv(1024)
            return struct.unpack_from("<i",response)[0],response
        for action in (8,9,10,11):
            assert op(action)[0] == -1, "retired operations must not reach Network"
        code_status, created = op(1, mode=1, method=b"studio-lab")
        assert code_status == 200 and len(created) > 22
        room = created[8:21].rstrip(b"\0")
        assert len(room) == 12
        find_status, found = op(2, mode=1, method=b"studio-lab")
        assert find_status == 200 and found[21] >= 1 and room == found[23:36].rstrip(b"\0")
        rpc_status, rpc = op(12, code=b"studio016", method=b"inventory", payload=b"\x07")
        assert rpc_status == 200 and rpc[21] == 1 and rpc[23] == 2
        assert op(7, code=room)[0] == 200
else:
    base,game,version = sys.argv[1:]
    assert re.fullmatch(r"http://127\.0\.0\.1:[0-9]+",base)
    assert re.fullmatch("[a-z0-9_-]+",game)
    device,session=sys.stdin.read().splitlines()
    assert all(re.fullmatch("[a-f0-9]{64}",key) for key in (device,session))
    from arclet_studio import match
    match.SIM=sys.executable
    assert match.sessions(base, dict(device=device, token=session, slot=0),
                          dict(id=game,version=version),
                          [str(Path(__file__).resolve()),"game"]) == 0
    print("Studio bridge: actual Network room create/find/leave and WASM RPC; old frame IDs refused.")
