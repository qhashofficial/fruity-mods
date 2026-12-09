"""Fake `device` module: keeps every SysEx message the script sends, for the test to decode."""


class Device:
    """What the script's `device` calls leave behind: `sent` holds one `bytes` per SysEx message, in order."""

    def __init__(self):
        self.sent = []

    def midiOutSysex(self, data):
        self.sent.append(bytes(data))
