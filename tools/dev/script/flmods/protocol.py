"""Wire format between the native mod and this script: one JSON object per SysEx message.

F0 7D 46 4D <JSON in 7-bit ASCII, non-ASCII escaped as \\uXXXX> F7, at most MAX_SYSEX bytes.
Request {"id", "cmd", ...}; reply {"id", "ok": true, "result"} or {"id", "ok": false, "error"};
event {"event", ...}. 0x7D is the manufacturer ID for non-commercial use, 46 4D is "FM".
"""
import json

HEADER = b"\xF0\x7D\x46\x4D"
MAX_SYSEX = 1024


def encode(msg: dict) -> bytes:
    data = HEADER + json.dumps(msg, ensure_ascii=True, separators=(",", ":")).encode("ascii") + b"\xF7"
    if len(data) > MAX_SYSEX:
        raise ValueError(f"message is {len(data)} bytes, the limit is {MAX_SYSEX}")
    return data


def decode(data: bytes) -> dict | None:
    """The message, or None for foreign SysEx and anything that isn't a JSON object."""
    if not (data.startswith(HEADER) and data.endswith(b"\xF7")):
        return None
    try:
        msg = json.loads(data[len(HEADER):-1].decode("ascii"))
    except ValueError:  # bad JSON or 8-bit data
        return None
    return msg if isinstance(msg, dict) else None
