"""Play Mode: pause, single frames and the values of a running scene, through shared memory.

The layout is PlayMode in studio/simulator/sim_main.cpp. The scene in the editor does not
change while the game runs; Changes holds what the author may carry over."""
import json
import struct
import sys
import time

from . import space
from .scenes import check

SLOT = 1 << 16
HEAD = 64
ROW = 72
SIZE = HEAD + 16 * ROW + 2 * SLOT
PAUSED, STEPS, MADE, WRITTEN, TAKEN, SEQUENCE, SIZES = (4 * i for i in range(7))
PERFORMANCE = 32
# Values every object has, by the name the game sees.
OWN = {k: "@" + k for k in (*space.AXES, "state", "visible")}


class Live:
    def __init__(self, path):
        self.path = path

    def word(self, file, at, value=None):
        file.seek(at)
        if value is None:
            return int.from_bytes(file.read(4), sys.byteorder)
        file.write((value & 0xffffffff).to_bytes(4, sys.byteorder))

    def open(self):
        return self.path.open("r+b", buffering=0)

    def control(self, action):
        check(action in ("pause", "resume", "step"), "action", "expected pause, resume or step")
        with self.open() as file:
            if action == "step":
                check(self.word(file, PAUSED), "action", "pause the game first")
                self.word(file, STEPS, self.word(file, STEPS) + 1)
                limit = time.monotonic() + 2
                while self.word(file, MADE) != self.word(file, STEPS) and time.monotonic() < limit:
                    time.sleep(.002)
                time.sleep(.05)  # the step was taken; now its frame is drawn
            else:
                self.word(file, PAUSED, int(action == "pause"))

    def state(self):
        """What the game shows now. `scene` is None in a game without scenes, and before the first one."""
        with self.open() as file:
            for _ in range(50):
                sequence = self.word(file, SEQUENCE)
                result = dict(paused=bool(self.word(file, PAUSED)), scene=None, objects=[])
                if not sequence:
                    return result
                size = self.word(file, SIZES + 4 * (sequence & 1))
                file.seek(HEAD + 16 * ROW + (sequence & 1) * SLOT)
                data = file.read(size)
                if self.word(file, SEQUENCE) == sequence:
                    return dict(result, **json.loads(data))
        raise ValueError("The game changes too fast to read")

    def performance(self, after=0):
        """The last measured second and its number, None while there is none newer than `after`."""
        with self.open() as file:
            file.seek(PERFORMANCE)
            data = file.read(32)
            number, elapsed, frames, *rest = struct.unpack("=8I", data)
            if number == after or number & 1 or not frames or self.word(file, PERFORMANCE) != number:
                return None
        values = dict(zip(("busy_us", "longest_us", "heap_used", "heap_peak", "heap_limit"), rest))
        return number, dict(frames=frames, elapsed_ms=elapsed // 1000, fps_x100=frames * 10**8 // elapsed,
                            mean_frame_us=elapsed // frames, **values)

    def change(self, slot, field, value):
        """Change a value of an object, or with slot -1 a number of the whole game."""
        state = self.state()
        if slot == -1:
            values = state.get("numbers", {})
            check(field in values, field, "not a number of this game")
            check(type(value) is int and -2147483648 <= value <= 2147483647, field, "expected a whole number")
            self.send(slot, "#" + field, value)
            return dict(scene=state["scene"], object="", copy=False, field=field, value=value, before=values[field])
        found = next((o for o in state["objects"] if o["slot"] == slot), None)
        check(found is not None, "slot", "no such object in the running scene")
        values = {k: found[k] for k in OWN if k in found} if field in OWN else found.get("values", {})
        check(field in values, field, "not a value of this object")
        now = values[field]
        check(type(value) is type(now) and -2147483648 <= value <= 2147483647, field,
              "expected true or false" if type(now) is bool else "expected a whole number")
        self.send(slot, OWN.get(field, field), value)
        return dict(scene=state["scene"], object=found["id"], copy=found["copy"], field=field, value=value, before=now)

    def send(self, slot, field, value):
        name = field.encode()
        check(len(name) < 64, field, "the name is too long")
        with self.open() as file:
            at = self.word(file, WRITTEN)
            check((at - self.word(file, TAKEN) & 0xffffffff) < 16, "game", "resume or step it: changes wait for the next frame")
            file.seek(HEAD + at % 16 * ROW)
            file.write(struct.pack("=ii64s", slot, value, name))
            self.word(file, WRITTEN, at + 1)


class Changes:
    def __init__(self):
        self.rows = []

    def clear(self):
        self.rows = []

    def add(self, change):
        """Remember the last value of each field. A copy made by the game is not in the scene,
        and a number of the game goes on changing by itself."""
        if change["copy"] or change["field"] == "state" or not change["object"]:
            return
        key = change["scene"], change["object"], change["field"]
        row = next((r for r in self.rows if (r["scene"], r["object"], r["field"]) == key), None)
        if row:
            row["value"] = change["value"]
        else:
            self.rows.append({k: change[k] for k in ("scene", "object", "field", "value", "before")})

    def chosen(self, numbers):
        check(self.rows, "changes", "nothing was changed in the running game")
        numbers = range(len(self.rows)) if numbers is None else numbers
        check(all(type(n) is int and 0 <= n < len(self.rows) for n in numbers) and len(numbers), "changes", "unknown change")
        return numbers

    def drop(self, numbers):
        numbers = set(self.chosen(numbers))
        self.rows = [r for i, r in enumerate(self.rows) if i not in numbers]

    @staticmethod
    def turned(objects, obj, world, spot):
        """The edits that put an object in 3D where it is in the running game."""
        from uuid import uuid4
        world = tuple(spot.get(k, v) for k, v in zip(space.AXES, world))
        parent = next((o for o in objects if o["id"] == obj.get("parent")), None)
        local = dict(zip(space.AXES, space.relative(space.place(objects, parent) if parent else None, world)))
        own = space.own(obj)
        if own is None:
            return [dict(op="add", id=obj["id"], value=dict(id="id_" + uuid4().hex, type="Position3D", **local))]
        return [dict(op="set", id=own["id"], field=k, value=v) for k, v in local.items() if own[k] != v]

    def edits(self, files, numbers):
        """The scene edits that give the chosen values to the objects of the draft."""
        from uuid import uuid4
        from .editor import place
        docs = {d["id"]: d for name, d in files.items() if name.endswith((".scene.json", ".prefab.json"))}
        moved, ops = {}, []
        for number in self.chosen(numbers):
            row = self.rows[number]
            head, *inner = row["object"].split(".")
            objects = docs[row["scene"]]["objects"] if row["scene"] in docs else []
            obj = next((o for o in objects if o["id"] == head), None)
            check(obj is not None, row["object"], "no longer in the scene")
            field, value = row["field"], row["value"]
            if field in space.AXES:
                check(not inner, row["object"], "move it in its prefab")
                moved.setdefault(head, (objects, obj, {}))[2][field] = value
            elif field == "visible":
                check(not inner, row["object"], "change it in its prefab")
                ops.append(dict(op="set", id=head, field="visible", value=value))
            else:
                owner, script = obj, None
                while script is None:
                    script = next((c for c in owner["components"] if c["type"] == "Script" and field in c.get("values", {})), None)
                    if script is None:
                        check("prefab" in owner and docs[owner["prefab"]]["objects"], row["object"], f"has no value {field}")
                        inside = docs[owner["prefab"]]["objects"]
                        owner = next((o for o in inside if o["id"] == inner[0]), inside[0]) if inner else inside[0]
                        inner = inner[1:]
                        check(owner is inside[0] or "prefab" not in owner, row["object"], "change it in its prefab")
                if any(script is c for c in obj["components"]):
                    ops.append(dict(op="field", id=script["id"], field=field, value=value))
                else:
                    ops.append(dict(op="override", id=head, component=script["id"], field=field, value=value))
        for head, (objects, obj, spot) in moved.items():
            if world := space.place(objects, obj):
                ops += self.turned(objects, obj, world, spot)
                continue
            now = dict(zip("xy", place(objects, obj)))
            position = next((c for c in obj["components"] if c["type"] == "Position2D"), None)
            if position:
                ops += [dict(op="set", id=position["id"], field=k, value=position[k] + v - now[k]) for k, v in spot.items()]
            else:
                offset = {k: spot.get(k, now[k]) - now[k] for k in "xy"}
                ops.append(dict(op="add", id=head, value=dict(id="id_" + uuid4().hex, type="Position2D", **offset)))
        return ops
