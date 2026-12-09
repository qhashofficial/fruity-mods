"""Fake `general` module: FL's scripting API version, the project's title and changed flag, the undo history and REC
events."""
from . import midi


class General:
    def __init__(self):
        self.version = 42  # MIDI scripting API of FL Studio 2026
        self.changed = 0
        self.title = ""
        self.undo = (1, 1, 0)  # (count, pos, last)
        self.rec = {}  # REC event id -> value
        self.rec_calls = []  # (event id, value, flags) per processRECEvent, in order

    def getVersion(self):
        return self.version

    def getChangedFlag(self):
        return self.changed

    def getProjectTitle(self):
        return self.title

    def getUndoHistoryCount(self):
        return self.undo[0]

    def getUndoHistoryPos(self):
        return self.undo[1]

    def getUndoHistoryLast(self):
        return self.undo[2]

    def processRECEvent(self, event_id, value, flags):
        self.rec_calls.append((event_id, value, flags))
        if flags & midi.REC_GetValue:
            return self.rec.get(event_id, 0)
        self.rec[event_id] = value
        return value
