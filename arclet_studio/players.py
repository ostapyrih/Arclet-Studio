"""Test players: Player 1 to 4 of the developer on virtual consoles, in Development only.

Arclet Network gives the signed-in developer a one-day session for one console. It goes from
here straight to a console this Studio started, and never to the log, the project or the protocol.
"""
import hashlib
import json
import re
from urllib.error import HTTPError

CAPABILITY = "[dev] players-v1"


def request(number, body=None):
    """Signs the player in on a console, or erases the player and everything it saved."""
    from .account import Account, reason
    module, base, store = Account(None).store()
    headers = dict(Authorization="Bearer " + Account.token(store))
    path = f"/api/v1/developer/test-players/{number}"
    try:
        with module.send(base, path, "POST" if body else "DELETE", body, **headers) as reply:
            return json.loads(reply.read(4096)) if body else None
    except HTTPError as exc:
        if exc.code == 401:
            exc.close()
            raise ValueError("Sign in to Arclet ID in Studio: Development needs your developer account") from None
        raise ValueError(reason(exc)) from None
    except OSError as exc:
        raise ValueError(reason(exc)) from None


def sign_in(line, proc, number):
    from .run import studio_reply
    line.write(b"j?\n")
    found = re.fullmatch(rb"player ([0-3]) ([0-9a-f]{64})", studio_reply(line, proc))
    if not found:
        raise ValueError("Every player of this console has an own Arclet ID. Choose the own profile for it in the Devices window, or reset the console")
    slot = int(found[1])
    reply = request(number, dict(device=hashlib.sha256(found[2]).hexdigest(), slot=slot))
    token = reply.get("token")
    if type(token) is not str or not re.fullmatch("[0-9a-f]{64}", token):
        raise ValueError("Unexpected answer of Arclet Network")
    line.write(b"j%d%s Player %d\n" % (slot, token.encode(), number))
    if studio_reply(line, proc) != b"player ready":
        raise ValueError("The console did not take the test player")


def sign_out(line, proc):
    """The console goes back to the profile its own user signed in with."""
    from .run import studio_reply
    line.write(b"j-\n")
    if studio_reply(line, proc) != b"player own":
        raise ValueError("The console did not return to its own profile")


def reset():
    for number in (1, 2):
        request(number)
