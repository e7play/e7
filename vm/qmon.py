#!/usr/bin/env python3
"""Talk to the running win10 VM through its QEMU QMP socket (vm/win10-qmp.sock).

  vm/qmon.py mon '<hmp command>'      run any HMP command through QMP (info status, system_powerdown ...)
  vm/qmon.py key ctrl-alt-delete      one key combo (QEMU key names, '-' separated)
  vm/qmon.py key win-r                'win' is an alias for meta_l
  vm/qmon.py type 'text'              type text (US layout), ~100 ms per key
  vm/qmon.py shot out.png             screendump -> PNG (needs Pillow)
  vm/qmon.py status                   shorthand for 'mon "info status"'

Works without a TTY, so it can be scripted; the GTK window stays fully usable by hand.
"""
import json
import os
import socket
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
SOCK = os.path.join(HERE, "win10-qmp.sock")
HOLD_MS = 60  # time each key stays pressed

BS, BT, DQ, SQ = chr(92), chr(96), chr(34), chr(39)

# char -> QEMU key name (US keyboard layout)
SPECIAL = {
    " ": "spc", "\t": "tab", "-": "minus", "=": "equal", ",": "comma", ".": "dot", "/": "slash",
    ";": "semicolon", SQ: "apostrophe", "[": "bracket_left", "]": "bracket_right",
    BS: "backslash", BT: "grave_accent",
}
SHIFTED = {
    ":": "shift-semicolon", DQ: "shift-apostrophe", "_": "shift-minus", "+": "shift-equal",
    "?": "shift-slash", "<": "shift-comma", ">": "shift-dot", "|": "shift-backslash",
    "{": "shift-bracket_left", "}": "shift-bracket_right", "~": "shift-grave_accent",
    "!": "shift-1", "@": "shift-2", "#": "shift-3", "$": "shift-4", "%": "shift-5",
    "^": "shift-6", "&": "shift-7", "*": "shift-8", "(": "shift-9", ")": "shift-0",
}


def _read_msg(f):
    line = f.readline()
    if not line:
        raise ConnectionError("QMP socket closed")
    return json.loads(line.decode("utf-8", "replace"))


def qmp(execute, arguments=None, timeout=15):
    """Run one QMP command on a fresh connection; skip async events; return the 'return' dict."""
    s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    s.settimeout(timeout)
    s.connect(SOCK)
    f = s.makefile("rb")
    greeting = _read_msg(f)
    if "QMP" not in greeting:
        raise ConnectionError("not a QMP greeting: %r" % greeting)
    s.sendall(b'{"execute": "qmp_capabilities"}\r\n')
    while "return" not in _read_msg(f):
        pass
    msg = {"execute": execute}
    if arguments is not None:
        msg["arguments"] = arguments
    s.sendall(json.dumps(msg).encode() + b"\r\n")
    reply = None
    while reply is None:
        m = _read_msg(f)
        if "error" in m:
            raise RuntimeError("QMP error: %s" % m["error"])
        if "return" in m:
            reply = m["return"]
    f.close()
    s.close()
    return reply


def hmp(cmd):
    return str(qmp("human-monitor-command", {"command-line": cmd})).rstrip("\r\n")


def sendkey(combo):
    keys = [{"type": "qcode", "data": k} for k in combo.split("-")]
    return qmp("send-key", {"keys": keys, "hold-time": HOLD_MS})


def type_text(text):
    unknown = set()
    for ch in text:
        if ch.isascii() and ch.isalnum():
            name = "shift-" + ch.lower() if ch.isupper() else ch.lower()
        elif ch in SPECIAL:
            name = SPECIAL[ch]
        elif ch in SHIFTED:
            name = SHIFTED[ch]
        else:
            unknown.add(ch)
            continue
        sendkey(name)
        time.sleep(HOLD_MS / 1000 + 0.04)
    if unknown:
        print("not typed (no key mapping):", " ".join(sorted(unknown)), file=sys.stderr)


def shot(png):
    ppm = os.path.abspath(png + ".ppm")
    qmp("screendump", {"filename": ppm})
    for _ in range(50):  # wait for QEMU to finish writing
        time.sleep(0.1)
        try:
            with open(ppm, "rb") as f:
                magic = f.read(2)
            if magic == b"P6":
                break
        except FileNotFoundError:
            pass
    try:
        from PIL import Image
        with Image.open(ppm) as im:
            im.save(png)
    finally:
        try:
            os.remove(ppm)
        except OSError:
            pass
    return png


def main(argv):
    if len(argv) < 2:
        print(__doc__)
        return 2
    cmd, args = argv[1], argv[2:]
    if cmd == "mon":
        print(hmp(" ".join(args)))
    elif cmd == "status":
        print(hmp("info status"))
    elif cmd == "key":
        for combo in args:
            print(sendkey(combo.replace("win", "meta_l")))
    elif cmd == "type":
        type_text(" ".join(args))
    elif cmd == "shot":
        print(shot(args[0]))
    else:
        print(__doc__)
        return 2
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
