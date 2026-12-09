"""Fake `mixer` module: mixer tracks with their names, colors, routes, levels, dock sides and effect slots."""


class Mixer:
    def __init__(self):
        self.track_count = 31
        self.names = {}
        self.colors = {}
        self.routes = set()  # (src, dst) pairs with an active send
        self.route_calls = []  # (src, dst, on) per setRouteTo, in order
        self.after_routing_calls = 0
        self.volumes = {}  # normalized, 0.8 = 0 dB
        self.dbs = {}
        self.pans = {}
        self.docks = {}
        self.seps = {}  # stereo separation, -1…1
        self.plugin_ids = {}  # (track, slot) -> id, when a test needs a known one
        self.calls = []  # (name, args) of calls that only act: focusEditor, setTrackNumber
        self.event_names = {}  # event id -> FL's name for it
        self.event_texts = {}  # (event id, raw value) -> FL's text for that value

    def trackCount(self):
        return self.track_count

    def getTrackName(self, i):
        return self.names.get(i, f"Insert {i}")

    def setTrackName(self, i, name):
        self.names[i] = name

    def getTrackColor(self, i):
        return self.colors.get(i, 0)

    def setTrackColor(self, i, color):
        self.colors[i] = color

    def getRouteSendActive(self, src, dst):
        return (src, dst) in self.routes

    def setRouteTo(self, src, dst, on):
        self.route_calls.append((src, dst, on))
        (self.routes.add if on else self.routes.discard)((src, dst))

    def afterRoutingChanged(self):
        self.after_routing_calls += 1

    def getTrackVolume(self, i, mode=0):
        return self.dbs.get(i, 0.0) if mode else self.volumes.get(i, 0.8)

    def getTrackDockSide(self, i):
        return self.docks.get(i, 1)  # FL: 0 left, 1 middle (its default), 2 right

    def getTrackPan(self, i):
        return self.pans.get(i, 0.0)

    def getTrackStereoSep(self, i):
        return self.seps.get(i, 0.0)

    def getTrackPluginId(self, i, slot):
        return self.plugin_ids.get((i, slot), (i << 6 | slot) << 16)  # distinct per slot

    def focusEditor(self, i, slot):
        self.calls.append(("focusEditor", (i, slot)))

    def setTrackNumber(self, i, flags=0):
        self.calls.append(("setTrackNumber", (i,)))

    def setTrackVolume(self, i, volume, pickupMode=0):
        self.volumes[i] = volume

    def setTrackPan(self, i, pan, pickupMode=0):
        self.pans[i] = pan

    def getEventIDName(self, index, shortName=0):
        return self.event_names.get(index, "")

    def getEventIDValueString(self, index, value):  # FL's format "Ii": both required, value raw
        return self.event_texts.get((index, value), "")
