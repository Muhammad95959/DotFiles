#!/usr/bin/env python3
"""showkeys.py — stdlib-only evdev key monitor for Quickshell showkeys module.

Reads /dev/input/event* keyboard devices (parsed from /proc/bus/input/devices),
decodes EV_KEY events via struct, tracks modifiers, prints one combo per line:

    SUPER + T
    CTRL + SHIFT + ESC
    SHIFT

Devices are rescanned periodically, so a keyboard plugged in — or permissions
fixed — after startup is picked up without restarting the daemon.

No third-party deps (no python-evdev needed). Requires read access to
/dev/input/event* — i.e. user must be in the `input` group:
    sudo usermod -aG input $USER   # then re-login
"""
import os
import select
import struct
import sys
import time

EV_KEY = 0x01

# struct input_event on 64-bit linux: long sec, long usec, u16 type, u16 code, s32 value
EVENT_FMT = "llHHi"
EVENT_SIZE = struct.calcsize(EVENT_FMT)

RESCAN_SECS = 3.0   # hotplug poll interval
REPEAT_SECS = 0.1   # min gap between prints for an auto-repeating key

# Keycodes from linux/input-event-codes.h (0-248 covers keyboards and media keys)
KEY_NAMES = {
    1: "ESC", 2: "1", 3: "2", 4: "3", 5: "4", 6: "5", 7: "6", 8: "7",
    9: "8", 10: "9", 11: "0", 12: "MINUS", 13: "EQUAL", 14: "BACKSPACE",
    15: "TAB", 16: "Q", 17: "W", 18: "E", 19: "R", 20: "T", 21: "Y",
    22: "U", 23: "I", 24: "O", 25: "P", 26: "LEFTBRACE", 27: "RIGHTBRACE",
    28: "ENTER", 29: "LEFTCTRL", 30: "A", 31: "S", 32: "D", 33: "F",
    34: "G", 35: "H", 36: "J", 37: "K", 38: "L", 39: "SEMICOLON",
    40: "APOSTROPHE", 41: "GRAVE", 42: "LEFTSHIFT", 43: "BACKSLASH",
    44: "Z", 45: "X", 46: "C", 47: "V", 48: "B", 49: "N", 50: "M",
    51: "COMMA", 52: "DOT", 53: "SLASH", 54: "RIGHTSHIFT", 55: "KPASTERISK",
    56: "LEFTALT", 57: "SPACE", 58: "CAPSLOCK", 59: "F1", 60: "F2",
    61: "F3", 62: "F4", 63: "F5", 64: "F6", 65: "F7", 66: "F8",
    67: "F9", 68: "F10", 69: "NUMLOCK", 70: "SCROLLLOCK", 71: "KP7",
    72: "KP8", 73: "KP9", 74: "KPMINUS", 75: "KP4", 76: "KP5", 77: "KP6",
    78: "KPPLUS", 79: "KP1", 80: "KP2", 81: "KP3", 82: "KP0", 83: "KPDOT",
    85: "ZENKAKUHANKAKU", 86: "102ND", 87: "F11", 88: "F12", 89: "RO",
    90: "KATAKANA", 91: "HIRAGANA", 92: "HENKAN", 93: "KATAKANAHIRAGANA",
    94: "MUHENKAN", 95: "KPJPCOMMA", 96: "KPENTER", 97: "RIGHTCTRL",
    98: "KPSLASH", 99: "SYSRQ", 100: "RIGHTALT", 101: "LINEFEED",
    102: "HOME", 103: "UP", 104: "PAGEUP", 105: "LEFT", 106: "RIGHT",
    107: "END", 108: "DOWN", 109: "PAGEDOWN", 110: "INSERT", 111: "DELETE",
    112: "MACRO", 113: "MUTE", 114: "VOLUMEDOWN", 115: "VOLUMEUP",
    116: "POWER", 117: "KPEQUAL", 118: "KPPLUSMINUS", 119: "PAUSE",
    120: "SCALE", 121: "KPCOMMA", 122: "HANGEUL", 123: "HANGUEL",
    124: "HANJA", 125: "LEFTMETA", 126: "RIGHTMETA", 127: "COMPOSE",
    128: "STOP", 129: "AGAIN", 130: "PROPS", 131: "UNDO", 132: "FRONT",
    133: "COPY", 134: "OPEN", 135: "PASTE", 136: "FIND", 137: "CUT",
    138: "HELP", 139: "MENU", 140: "CALC", 141: "SETUP", 142: "SLEEP",
    143: "WAKEUP", 144: "FILE", 145: "SENDFILE", 146: "DELETEFILE",
    147: "XFER", 148: "PROG1", 149: "PROG2", 150: "WWW", 151: "MSDOS",
    152: "COFFEE", 153: "ROTATE_DISPLAY", 154: "CYCLEWINDOWS",
    155: "MAIL", 156: "BOOKMARKS", 157: "COMPUTER", 158: "BACK",
    159: "FORWARD", 160: "CLOSECD", 161: "EJECTCD", 162: "EJECTCLOSECD",
    163: "NEXTSONG", 164: "PLAYPAUSE", 165: "PREVIOUSSONG", 166: "STOPCD",
    167: "RECORD", 168: "REWIND", 169: "PHONE", 170: "ISO", 171: "CONFIG",
    172: "HOMEPAGE", 173: "REFRESH", 174: "EXIT", 175: "MOVE", 176: "EDIT",
    177: "SCROLLUP", 178: "SCROLLDOWN", 179: "KPLEFTPAREN", 180: "KPRIGHTPAREN",
    181: "NEW", 182: "REDO", 183: "F13", 184: "F14", 185: "F15", 186: "F16",
    187: "F17", 188: "F18", 189: "F19", 190: "F20", 191: "F21", 192: "F22",
    193: "F23", 194: "F24", 200: "PLAYCD", 201: "PAUSECD", 202: "PROG3",
    203: "PROG4", 204: "ALL_APPLICATIONS", 205: "SUSPEND", 206: "CLOSE",
    207: "PLAY", 208: "FASTFORWARD", 209: "BASSBOOST", 210: "PRINT",
    211: "HP", 212: "CAMERA", 213: "SOUND", 214: "QUESTION", 215: "EMAIL",
    216: "CHAT", 217: "SEARCH", 218: "CONNECT", 219: "FINANCE", 220: "SPORT",
    221: "SHOP", 222: "ALTERASE", 223: "CANCEL", 224: "BRIGHTNESSDOWN",
    225: "BRIGHTNESSUP", 226: "MEDIA", 227: "SWITCHVIDEOMODE",
    228: "KBDILLUMTOGGLE", 229: "KBDILLUMDOWN", 230: "KBDILLUMUP",
    231: "SEND", 232: "REPLY", 233: "FORWARDMAIL", 234: "SAVE",
    235: "DOCUMENTS", 236: "BATTERY", 237: "BLUETOOTH", 238: "WLAN",
    239: "UWB", 240: "UNKNOWN", 241: "VIDEO_NEXT", 242: "VIDEO_PREV",
    243: "BRIGHTNESS_CYCLE", 244: "BRIGHTNESS_AUTO", 245: "DISPLAY_OFF",
    246: "WWAN", 247: "RFKILL", 248: "MICMUTE",
}

MODIFIER_CODES = {29, 42, 54, 56, 97, 100, 125, 126}

PRETTY = {
    "LEFTCTRL": "CTRL", "RIGHTCTRL": "CTRL",
    "LEFTSHIFT": "SHIFT", "RIGHTSHIFT": "SHIFT",
    "LEFTALT": "ALT", "RIGHTALT": "ALT",
    "LEFTMETA": "SUPER", "RIGHTMETA": "SUPER",
    "DELETE": "DEL", "INSERT": "INS", "PAGEUP": "PGUP", "PAGEDOWN": "PGDN",
    "CAPSLOCK": "CAPS", "NUMLOCK": "NUMLK", "SCROLLLOCK": "SCRLK",
    "SYSRQ": "PRTSC", "102ND": "<", "LEFTBRACE": "[", "RIGHTBRACE": "]",
    "SEMICOLON": ";", "APOSTROPHE": "'", "GRAVE": "`", "COMMA": ",",
    "DOT": ".", "SLASH": "/", "MINUS": "-", "EQUAL": "=", "BACKSLASH": "\\",
    "KPASTERISK": "KP*", "KPMINUS": "KP-", "KPPLUS": "KP+", "KPDOT": "KP.",
    "KPSLASH": "KP/", "KPCOMMA": "KP,", "KPEQUAL": "KP=",
    "NEXTSONG": "NEXT", "PREVIOUSSONG": "PREV", "PLAYPAUSE": "PLAY",
    "VOLUMEUP": "VOL+", "VOLUMEDOWN": "VOL-",
    "BRIGHTNESSUP": "BRI+", "BRIGHTNESSDOWN": "BRI-",
}

MOD_ORDER = {"SUPER": 0, "CTRL": 1, "ALT": 2, "SHIFT": 3}


def warn(msg):
    print(f"showkeys: {msg}", file=sys.stderr, flush=True)


def pretty(code):
    raw = KEY_NAMES.get(code, f"KEY{code}")
    return PRETTY.get(raw, raw)


def find_keyboards():
    """Return /dev/input/event* paths whose device exports a kbd handler."""
    try:
        with open("/proc/bus/input/devices", encoding="utf-8", errors="replace") as f:
            text = f.read()
    except OSError as e:
        warn(f"cannot read /proc/bus/input/devices: {e}")
        return []
    paths = set()
    for block in text.split("\n\n"):
        handlers = []
        for line in block.splitlines():
            if line.startswith("H: Handlers="):
                handlers = line[len("H: Handlers="):].split()
                break
        if "kbd" not in handlers:
            continue
        for token in handlers:
            if token.startswith("event"):
                paths.add("/dev/input/" + token)
                break
    return sorted(paths)


def open_devices(fds, warned):
    """Open any keyboard node not already monitored; report failures once each."""
    opened = []
    for path in find_keyboards():
        if path in fds.values():
            continue
        try:
            fd = os.open(path, os.O_RDONLY | os.O_NONBLOCK)
        except PermissionError:
            if path not in warned:
                warned.add(path)
                warn(f"permission denied on {path} — add user to 'input' group: "
                     "sudo usermod -aG input $USER, then re-login")
        except OSError as e:
            if path not in warned:
                warned.add(path)
                warn(f"cannot open {path}: {e}")
        else:
            fds[fd] = path
            opened.append(path)
    if opened:
        warn("listening on " + ", ".join(opened))


def close_device(fds, leftover, fd):
    fds.pop(fd, None)
    leftover.pop(fd, None)
    try:
        os.close(fd)
    except OSError:
        pass


def combo(held, name):
    if not held:
        return name
    mods = sorted(set(held.values()), key=lambda m: MOD_ORDER.get(m, 9))
    return " + ".join(mods + [name])


def main():
    fds = {}        # fd -> device path
    leftover = {}   # fd -> partial event bytes
    held = {}       # modifier keycode -> pretty name
    printed = {}    # keycode -> monotonic time of last print (repeat throttle)
    warned = set()

    open_devices(fds, warned)
    if not fds:
        warn("no readable keyboard devices yet — waiting (in 'input' group?)")

    while True:
        try:
            ready, _, _ = select.select(list(fds), [], [], RESCAN_SECS)
        except OSError as e:
            warn(f"select failed: {e}")
            return 1

        if not ready:  # idle: look for hotplugged keyboards
            open_devices(fds, warned)
            continue

        for fd in ready:
            try:
                data = os.read(fd, EVENT_SIZE * 64)
            except BlockingIOError:
                continue
            except OSError:
                close_device(fds, leftover, fd)  # unplugged or vanished
                continue
            if not data:  # EOF: keep going and select would spin on this fd
                close_device(fds, leftover, fd)
                continue

            buf = leftover.pop(fd, b"") + data
            usable = len(buf) - len(buf) % EVENT_SIZE
            if usable:
                leftover[fd] = buf[usable:]
                for _, _, typ, code, val in struct.iter_unpack(EVENT_FMT, buf[:usable]):
                    if typ != EV_KEY or code >= 0x100:  # 0x100+ are BTN_* (mouse etc.)
                        continue

                    is_mod = code in MODIFIER_CODES
                    name = pretty(code)

                    if val == 0:  # release
                        if is_mod:
                            held.pop(code, None)
                        continue

                    if val == 2:  # autorepeat — throttle so we don't flood stdout
                        now = time.monotonic()
                        if now - printed.get(code, 0.0) < REPEAT_SECS:
                            continue
                        printed[code] = now

                    if is_mod:
                        held[code] = name
                        print(name, flush=True)
                    else:
                        print(combo(held, name), flush=True)


if __name__ == "__main__":
    try:
        sys.exit(main())
    except KeyboardInterrupt:
        sys.exit(0)
