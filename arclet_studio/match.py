#!/usr/bin/env python3
"""Build a game and launch a Studio online match with a short-lived seat key."""
import argparse
from concurrent.futures import ThreadPoolExecutor
from contextlib import ExitStack
from hashlib import sha256
from .cloud import Cloud
from . import simulation
import getpass
import json
import os
from pathlib import Path
import re
import secrets
import subprocess
import sys
from urllib.parse import urlparse
from urllib.request import Request, urlopen
from urllib.error import HTTPError, URLError

SIM = None  # Owned by the active match session in this worker process.


def api(base, op, data):
    request = Request(base + "/api/v1/id/" + op, json.dumps(data).encode(),
                      {"Content-Type": "application/json"})
    with urlopen(request, timeout=12) as result:
        return json.load(result)


def session_action(action):
    actions = ("", "Create", "Find", "Join", "Resume", "Start", "Invite", "Leave")
    if 1 <= action <= 7:
        return "session" + actions[action]
    if 8 <= action <= 11:
        raise ValueError("Game Records operations are retired")
    if action == 12:
        return "gameRPC"
    if 13 <= action <= 20:
        raise ValueError("Lobby operations are retired")
    if 24 <= action <= 26:
        return ("queueJoin","queuePoll","queueCancel")[action-24]
    if 27 <= action <= 29:
        return ("instancePrepare","instanceJoin","instanceTransfer")[action-27]
    raise ValueError("Unknown Session operation")


def sessions(base, session, meta, args):
    """The game controls its own session. The parent keeps the account token."""
    import socket
    from .platform_io import session_pair
    import struct
    major, minor, patch = map(int, meta["version"].split("."))
    version = major << 16 | minor << 8 | patch
    modes = ("", "relay", "wasm")
    def string(b):
        return b.split(b"\0", 1)[0].decode("ascii")

    def exchange(data):
        cursor, action, limit, flags, mode, code, tag, save, nick = struct.unpack("<I4B13s25s25s21s", data[:92])
        name = session_action(action)
        request = dict(session, action=name, game=meta["id"], version=version,
                       limit=limit, public=bool(flags & 1), late=bool(flags & 2), cursor=cursor,
                       operation=modes[mode], code=string(code), text=string(tag), detail=string(save), nick=string(nick))
        if action>=27:
            if len(data)!=157 or data[-1]!=0:
                raise ValueError("Invalid Runtime instance frame")
            instance_key=data[92:].split(b"\0",1)[0].decode("utf-8")
            if not instance_key:
                raise ValueError("Empty instance key")
            request.update(detail=instance_key)
        elif action>=24:
            if len(data)!=157:
                raise ValueError("Invalid matchmaking frame")
            queue_id = string(data[92:])
            if action!=24 and not re.fullmatch("[a-f0-9]{64}",queue_id):
                raise ValueError("Invalid matchmaking ticket")
            request.update(code=queue_id)
        elif action==12:
            request.update(operation=data[92:].hex(), limit=1)
        page = api(base, "lobby", request)
        if action>=27:
            instance_id=page["instance"]["id"]
            code=page.get("lobby",{}).get("code","")
            packed=struct.pack("<Q13s3x",instance_id,code.encode())
            host=page.get("matchHost") or urlparse(base).hostname
            return struct.pack("<i184s65s256s",200,packed,page.get("ticket","").encode(),host.encode())
        if action>=24:
            q=page["queue"]
            states=("","waiting","assigned","cancelled","disabled","expired","ended")
            code=page.get("lobby",{}).get("code","")
            packed=struct.pack("<B13s65s",states.index(q["state"]),code.encode(),q.get("ticket","").encode())
            host=page.get("matchHost") or urlparse(base).hostname
            return struct.pack("<i184s65s256s",200,packed,page.get("ticket","").encode(),host.encode())
        items = page.get("items", [])[:4]
        next_value,code=page.get("next",0),page.get("code","")
        result = struct.pack("<I13sBB", next_value, code.encode(),
                             len(items), page.get("canCreate", False))
        if action == 12:
            raw = bytes.fromhex(page.get("value", ""))
            result = struct.pack("<I13sBB", page.get("next", 0), b"", len(raw), 0)+raw
        for item in items:
            result += struct.pack("<13s25sBBB", item["text"].encode(), item.get("status", "").encode(),
                                  item.get("online", 0), item["id"], modes.index(item["state"]))
        host = page.get("matchHost") or urlparse(base).hostname
        return struct.pack("<i184s65s256s", 200, result, page.get("ticket", "").encode(), host.encode())

    with session_pair() as (parent, child, options):
        fd = child.fileno()
        env = dict(os.environ, ARCLET_SESSION_FD=str(fd))
        with subprocess.Popen([SIM, *args], env=env, **options) as proc:
            child.close()
            parent.settimeout(.2)
            while proc.poll() is None:
                try:
                    data = parent.recv(256)
                except socket.timeout:
                    continue
                try:
                    response = exchange(data)
                except HTTPError as e:
                    response = struct.pack("<i", e.code)
                except (ValueError, KeyError, IndexError, OSError, struct.error):
                    response = struct.pack("<i", -1)
                try:
                    parent.send(response)
                except OSError:
                    break
            return proc.wait()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("game", type=Path)
    parser.add_argument("--nick", required=True, action="append", help="Repeat for additional clients")
    parser.add_argument("--cloud", dest="save_backups", action="store_true",
                        help="Sync OS Save Backups, including offline games (not Cloud Data)")
    parser.add_argument("--development",action="store_true",help="Local Compose with its own database")
    parser.add_argument("--lag",type=int,default=0,help="Inbound UDP delay in milliseconds")
    parser.add_argument("--loss",type=int,default=0,help="Inbound UDP loss percentage")
    parser.add_argument("--cut",type=int,default=0,help="Disconnect after N seconds")
    parser.add_argument("--stats",action="store_true")
    parser.add_argument("--network", default="https://arclet.ostapyrih.com")
    parser.add_argument("--in-game",action="store_true",help="Let the game manage its Sessions")
    args = parser.parse_args()
    base = "http://127.0.0.1:8787" if args.development else args.network.rstrip("/")
    if not (0<=args.lag<=5000 and 0<=args.loss<=100 and 0<=args.cut<=86400):
        parser.error("Invalid network simulation parameters")
    os.environ.update(ARCLET_LAG=str(args.lag),ARCLET_LOSS=str(args.loss),ARCLET_CUT=str(args.cut))
    if args.stats:
        os.environ["ARCLET_STATS"]="1"
    if args.save_backups:
        os.environ["ARCLET_CLOUD"]="1"
    if not base.startswith("https://") and base != "http://127.0.0.1:8787":
        parser.error("Use an HTTPS service")
    if not all(re.fullmatch("[a-zA-Z0-9_]{3,20}", n) for n in args.nick):
        parser.error("Invalid nickname")
    meta = json.loads((args.game / "game.json").read_text())
    if not re.fullmatch("[a-zA-Z0-9_-]{1,63}",meta["id"]):
        parser.error("Invalid game ID")
    if len(set(n.lower() for n in args.nick))!=len(args.nick) or len(args.nick)>32:
        parser.error("Use up to 32 distinct accounts")
    if not args.save_backups and not meta.get("sessions") and not meta.get("server") and not any("match" in meta.get(k, {}).get("features", [])
                                          for k in ("requires", "uses")):
        parser.error("This game has no match support")
    folder = Path.home() / ".arclet" / "studio"
    if base!="https://arclet.ostapyrih.com":
        folder /= sha256(base.encode()).hexdigest()[:16]
    folder.mkdir(mode=0o700,parents=True,exist_ok=True)

    def launch_client(client):
        session, cloud, params = client
        if meta.get("sessions") or args.in_game or meta.get("server") or any(
                "match" in meta.get(k,{}).get("features",[]) for k in ("requires","uses")):
            status = sessions(base,session,meta,params)
        else:
            status = subprocess.call([SIM,*params])
        if cloud and status==0:
            cloud.upload()
        return status or 0

    global SIM
    with ExitStack() as stack:
        SIM = stack.enter_context(simulation(args.game))
        clients = []
        for nick in args.nick:
            path = folder / (nick.lower()+".device")
            if not path.exists():
                with path.open("x") as f:
                    os.fchmod(f.fileno(),0o600)
                    f.write(secrets.token_hex(32))
            session = dict(device=path.read_text().strip(),slot=0)
            password = getpass.getpass(f"{nick} @ {base}: ")
            session["token"] = api(base,"login",dict(session,nick=nick,password=password))["token"]
            stack.callback(api,base,"logout",session)
            directory = folder/nick.lower()/meta["id"]
            cloud = None
            if args.save_backups:
                def call(action, account=session, **kw):
                    return api(base,"lobby",dict(account,game=meta["id"],action=action,**kw))
                cloud = Cloud(directory/"cloud",call)
                cloud.before()
                directory = cloud.folder
            directory.mkdir(parents=True,exist_ok=True)
            clients.append((session,cloud,["--window","--saves",str(directory)]))
        with ThreadPoolExecutor(max_workers=len(clients)) as pool:
            return int(any(list(pool.map(launch_client,clients))))


if __name__ == "__main__":
    try:
        sys.exit(main())
    except HTTPError as e:
        sys.exit(f"HTTP {e.code}. Check login, room, game version and Store module.")
    except URLError as e:
        sys.exit(str(e))
