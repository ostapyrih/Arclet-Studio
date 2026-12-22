"""Local player-only Cloud Database and Storage. No account, endpoint or server authority."""
from decimal import Decimal
import json
from pathlib import Path
import re
import sqlite3

LIMIT = 4096
FILE_LIMIT = 8 << 20
# What Arclet Network keeps for a game and for the private objects of one player. Objects are not counted.
VOLUME = {False: (2 << 30, 64 << 20), True: (2 << 30, 128 << 20)}
OVERHEAD = 256  # charged for each object
LABEL = re.compile(r"[A-Za-z0-9_-]{1,48}")
ACTIONS = ("read", "create", "update", "delete")


def require(ok):
    if not ok:
        raise ValueError("Invalid Local Database data")


def unique(pairs):
    result = dict(pairs)
    require(len(result) == len(pairs))
    return result


def number(raw):
    exponent = raw.lower().partition("e")[2]
    require(not exponent or abs(int(exponent)) <= 128)
    return Decimal(raw)


def decode(raw):
    return json.loads(raw.decode("utf8"), object_pairs_hook=unique, parse_float=number,
                      parse_constant=lambda _: require(False))


def canonical(value, depth=0):
    """Match JSONB object ordering, separators and exponent expansion."""
    if isinstance(value, dict):
        require(depth < 32)
        keys = sorted(value, key=lambda k: (len(k.encode()), k))
        return "{" + ", ".join(canonical(k) + ": " + canonical(value[k], depth+1) for k in keys) + "}"
    if isinstance(value, list):
        require(depth < 32)
        return "[" + ", ".join(canonical(v, depth+1) for v in value) + "]"
    if isinstance(value, Decimal):
        return format(value if value else abs(value), "f")
    if isinstance(value, str):
        require("\0" not in value)
    return json.dumps(value, ensure_ascii=False, allow_nan=False)


def expression(expr, owner, budget, depth=0):
    budget[0] -= 1
    require(budget[0] >= 0 and depth <= 7)
    if type(expr) is bool:
        return expr
    if isinstance(expr, str):
        return {"signedIn": True, "isOwner": owner}[expr]
    require(isinstance(expr, dict) and len(expr) == 1)
    op, child = next(iter(expr.items()))
    if op == "not":
        return not expression(child, owner, budget, depth+1)
    require(op in ("and", "or") and isinstance(child, list) and 2 <= len(child) <= 8)
    values = [expression(v, owner, budget, depth+1) for v in child]
    return (all if op == "and" else any)(values)


def numeric(value, kind):
    require(type(value) in (int, Decimal) and len(str(value)) <= 128)
    require(kind == "number" or (kind == "integer" and value == int(value)))


class Policy:
    def __init__(self, spec, storage=False):
        require(isinstance(spec, dict) and set(spec) <= {"scope", "schema", "rules", "seed"})
        self.schema = spec.get("schema", 1)
        require(type(self.schema) is int and 0 < self.schema < 2**31)
        require(spec["scope"] in ("private", "shared"))
        self.shared = spec["scope"] == "shared"
        rules = spec["rules"]
        require(isinstance(rules, dict) and type(rules["version"]) is int and rules["version"] == 1)
        require(len(canonical(rules).encode()) <= 8192 and set(rules) <= {"version", "validate", *ACTIONS})
        budget = [64]
        self.allowed = {action for action in ACTIONS if action in rules
                        and expression(rules[action], not self.shared, budget)}
        self.fields = None
        self.max_bytes = FILE_LIMIT if storage else LIMIT
        if "validate" not in rules:
            return
        validation = rules["validate"]
        if storage:
            require(isinstance(validation, dict) and set(validation) == {"file"})
            file = validation["file"]
            require(isinstance(file, dict) and set(file) <= {"maxBytes", "contentTypes"})
            # MIME sniffing belongs to Network. Never accept a restricted type unchecked.
            require(file.get("contentTypes", []) == [])
            self.max_bytes = file["maxBytes"]
            require(type(self.max_bytes) is int and self.max_bytes > 0)
            return
        require(isinstance(validation, dict) and set(validation) == {"fields"})
        self.fields = validation["fields"]
        require(isinstance(self.fields, dict) and len(self.fields) <= 32)
        for key, field in self.fields.items():
            require(re.fullmatch("[a-zA-Z_][a-zA-Z_0-9]{0,47}", key) and isinstance(field, dict))
            require(set(field) <= {"type", "required", "min", "max", "maxLength"})
            kind = field["type"]
            require(kind in ("string", "boolean", "object", "array", "number", "integer"))
            require(type(field.get("required", False)) is bool)
            if "maxLength" in field:
                n = field["maxLength"]
                require(kind == "string" and type(n) is int and 0 <= n <= LIMIT)
            for bound in ("min", "max"):
                if bound in field:
                    numeric(field[bound], kind)
            if "min" in field and "max" in field:
                require(field["min"] <= field["max"])

    def validate(self, doc):
        require(isinstance(doc, dict))
        if self.fields is None:
            return
        require(doc.keys() <= self.fields.keys())
        for key, field in self.fields.items():
            if key not in doc:
                require(not field.get("required"))
                continue
            value, kind = doc[key], field["type"]
            if kind in ("integer", "number"):
                numeric(value, kind)
                require(field.get("min", value) <= value <= field.get("max", value))
            else:
                require(type(value) is {"string": str, "boolean": bool, "array": list, "object": dict}[kind])
                if kind == "string":
                    require(len(value) <= field.get("maxLength", LIMIT))


def configuration(root, service="database"):
    storage = service == "storage"
    demo = "files-demo" if storage else "database-demo"
    path = root / "studio" / (service + ".json")
    if not path.exists() and not path.is_symlink():
        if json.loads((root / "game.json").read_bytes()).get("id") == demo:
            path = Path(__file__).with_name(demo + ".json")
        else:
            return {}
    else:
        require(path.resolve().is_relative_to(root.resolve()) and path.is_file())
    try:
        with path.open("rb") as source:
            raw = source.read(1024 * 1024 + 1)
        require(len(raw) <= 1024 * 1024)
        spec = decode(raw)
        require(isinstance(spec, dict) and set(spec) == {"collections"})
        collections = spec["collections"]
        require(isinstance(collections, dict))
        for name, cfg in collections.items():
            require(LABEL.fullmatch(name))
            if isinstance(cfg.get("rules"), str):
                rules_path = (path.parent / cfg["rules"]).resolve()
                require(rules_path.is_relative_to(path.parent.resolve()) and rules_path.is_file())
                with rules_path.open("rb") as source:
                    rules = source.read(8193)
                require(len(rules) <= 8192)
                cfg["rules"] = decode(rules)
            policy = Policy(cfg, storage)
            seeds = cfg.get("seed", [])
            require(isinstance(seeds, list) and len(seeds) <= 1024)
            if storage:
                require(not seeds)
            seen = set()
            for item in seeds:
                owner = item.get("player", 0)
                require(type(owner) is int and (owner == 0 if policy.shared else owner in (1, 2)))
                require(LABEL.fullmatch(item["key"]) and (owner, item["key"]) not in seen)
                seen.add((owner, item["key"]))
                policy.validate(item["document"])
                require(len(canonical(item["document"]).encode()) <= LIMIT)
        return collections
    except (ValueError, KeyError, TypeError, AttributeError, RecursionError, ArithmeticError):
        raise ValueError(f"Invalid studio/{service}.json") from None


class Database:
    def __init__(self, path, collections, *, storage=False):
        self.storage = storage
        self.policies = {name: Policy(spec, storage) for name, spec in collections.items()}
        self.db = sqlite3.connect(path)
        with self.db:
            self.db.execute("""CREATE TABLE IF NOT EXISTS docs(
                revision INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT, owner INTEGER,
                key TEXT, schema INTEGER, body BLOB, UNIQUE(name, owner, key))""")
            if storage:
                self.db.execute("""CREATE TABLE IF NOT EXISTS chunks(
                    revision INTEGER, part INTEGER, data BLOB, PRIMARY KEY(revision,part))""")
            self.db.execute("CREATE TABLE IF NOT EXISTS initialized (id INTEGER PRIMARY KEY)")
            if self.db.execute("INSERT OR IGNORE INTO initialized VALUES(1)").rowcount:
                for name, spec in collections.items():
                    for row in spec.get("seed", []):
                        self.insert(name, row.get("player", 0), row["key"], canonical(row["document"]).encode())

    def insert(self, name, owner, key, body):
        rev = self.db.execute("INSERT INTO docs(name,owner,key,schema,body) VALUES(?,?,?,?,?)",
                               (name, owner, key, self.policies[name].schema, len(body) if self.storage else body)).lastrowid
        if self.storage:
            self.db.executemany("INSERT INTO chunks VALUES(?,?,?)",
                                ((rev, i, body[i:i+4096]) for i in range(0, len(body), 4096)))
        return rev

    def room(self, owner, row, size):
        """Whether an object of `size` bytes fits in place of `row`."""
        measure = "body" if self.storage else "length(body)"
        old = 0 if not row else row[2] if self.storage else len(row[2])
        grow = size - old + (0 if row else OVERHEAD)
        game, player = VOLUME[self.storage]
        used, own = self.db.execute(
            f"SELECT coalesce(sum({measure}+?),0), coalesce(sum(({measure}+?)*(owner=?)),0) FROM docs",
            (OVERHEAD, OVERHEAD, owner)).fetchone()
        return grow <= 0 or used + grow <= game and (not owner or own + grow <= player)

    def request(self, player, action, name, key, schema=0, revision=0, data=b"", sink=None):
        """Return (status, schema, revision, body). Serialize compare-and-set with writers."""
        try:
            require(type(player) is int and player > 0 and LABEL.fullmatch(name) and LABEL.fullmatch(key))
            require(action in ("get", "put", "delete") and len(data) <= (FILE_LIMIT if self.storage else LIMIT))
            require(type(schema) is int and type(revision) is int and 0 <= revision < 2**63)
            require((schema == revision == 0) if action == "get" else 0 < schema < 2**31)
            if self.storage and action == "put":
                require(isinstance(data, (bytes, memoryview)) and data)
            elif action == "put":
                doc = decode(data)
                require(isinstance(doc, dict))
                data = canonical(doc).encode()
                require(len(data) <= LIMIT)
            else:
                require(not data)
            policy = self.policies.get(name)
            if policy is None:
                return 403, 0, 0, b""
            owner = 0 if policy.shared else player
            args = name, owner, key
            where = " WHERE name=? AND owner=? AND key=?"
            with self.db:
                self.db.execute("BEGIN IMMEDIATE")
                row = self.db.execute("SELECT schema,revision,body FROM docs" + where, args).fetchone()
                rule = {"get": "read", "put": "update" if row else "create", "delete": "delete"}[action]
                if rule not in policy.allowed:
                    return 403, 0, 0, b""
                if action == "get":
                    if not row:
                        return 404, 0, 0, b""
                    if not self.storage:
                        return 200, *row
                    version, rev, size = row
                    if sink is not None and size > len(sink):
                        return 413, 0, 0, b""
                    target = sink if sink is not None else bytearray(size)
                    offset = 0
                    for part, chunk in self.db.execute("SELECT part,data FROM chunks WHERE revision=? ORDER BY part", (rev,)):
                        if part != offset or offset + len(chunk) > size:
                            return -94, 0, 0, b""
                        target[offset:offset+len(chunk)] = chunk
                        offset += len(chunk)
                    if offset != size:
                        return -94, 0, 0, b""
                    return 200, version, rev, target[:size] if sink is not None else bytes(target)
                if action == "put":
                    if self.storage:
                        require(len(data) <= policy.max_bytes)
                    else:
                        policy.validate(doc)
                if schema != policy.schema or revision != (row[1] if row else 0) or (not row and action == "delete"):
                    return 409, 0, 0, b""
                if action == "put" and not self.room(owner, row, len(data)):
                    return 429, 0, 0, b""
                if row:
                    if self.storage:
                        self.db.execute("DELETE FROM chunks WHERE revision=?", (row[1],))
                    self.db.execute("DELETE FROM docs" + where, args)
                if action == "delete":
                    return 204, 0, 0, b""
                return 204, schema, self.insert(*args, data), b""
        except (ValueError, TypeError, RecursionError, ArithmeticError):
            return 400, 0, 0, b""
        except sqlite3.Error:
            return 503, 0, 0, b""
