"""Fake `playlist` module: the Playlist's track count, names and colors."""


class Playlist:
    def __init__(self):
        self.track_count = 500
        self.names = {}
        self.colors = {}

    def trackCount(self):
        return self.track_count

    def setTrackName(self, i, name):
        self.names[i] = name

    def setTrackColor(self, i, color):
        self.colors[i] = color
