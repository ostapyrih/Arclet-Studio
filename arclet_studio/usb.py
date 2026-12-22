"""Consoles on a USB cable. A serial port says only which chip is on the cable, so the name of
a console is what it told about itself the last time Studio or the CLI talked to it."""
import json

import arclet_sdk as sdk

# USB chips of the boards Arclet OS runs on: Espressif, Silicon Labs, WCH and FTDI. This leaves
# out the ports of the computer itself, such as COM1, and Bluetooth.
CHIPS = {0x303A, 0x10C4, 0x1A86, 0x0403}
NAMES = {
    "breadboard-mono": "Breadboard Mono", "kodeck-v05": "Kodeck v0.5", "h1-s3-r1": "H1",
    "heltec-v3": "Heltec V3", "devkit-color": "DevKit Color", "gamepad-color": "Gamepad Color",
}


def ports():
    from serial.tools.list_ports import comports
    return sorted((p for p in comports() if p.vid in CHIPS), key=lambda p: p.device)


def identity(port):
    serial = (port.serial_number or "").strip()
    # Cheap adapters share one number: tell them apart by the socket they are in.
    place = serial if len(serial.strip("0")) > 1 else port.location or port.device
    return f"{port.vid:04x}:{port.pid or 0:04x}:{place}"


def known():
    try:
        data = json.loads((sdk.home() / "studio/usb.json").read_text("utf-8"))
        return data if isinstance(data, dict) else {}
    except (OSError, ValueError):
        return {}


def listed():
    """`board` and `name` are None until the console on this port has answered once."""
    boards = known()
    rows = []
    for port in ports():
        board = boards.get(identity(port))
        name = NAMES.get(board, board or "Arclet") if board is not None else None
        rows.append(dict(port=port.device, board=board or None, name=name))
    return rows


def remember(device, board):
    """`board` is empty when the console answered without its name: developer mode is off."""
    try:
        port = next((p for p in ports() if p.device == device), None)
        if port is None:
            return
        boards, key = known(), identity(port)
        if boards.get(key) == board or not board and key in boards:
            return
        file = sdk.home() / "studio/usb.json"
        file.parent.mkdir(parents=True, exist_ok=True)
        temp = file.with_name(".usb.json")
        temp.write_text(json.dumps(dict(boards, **{key: board})), encoding="utf-8")
        temp.replace(file)
    except (ImportError, OSError):
        pass  # only the name in the list depends on it
