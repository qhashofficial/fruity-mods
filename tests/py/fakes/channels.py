"""Fake `channels` module: the Channel rack's types, names, colors, mixer targets and step grid."""


class Channels:
    """Channel rack by global index: the mod's model uses global indices, so every call passes useGlobalIndex=True."""

    def __init__(self):
        self.types = {}
        self.names = {}
        self.colors = {}  # FL's API colors (0xAARRGGBB)
        self.targets = {}  # channel -> target mixer track
        self.grid = {}  # (pattern, channel, step) -> value, in the current pattern of `patterns`
        self.patterns = None

    @staticmethod
    def check_global(use_global_index):
        if use_global_index is not True:
            raise ValueError("channel calls pass useGlobalIndex=True")

    def getChannelType(self, i, useGlobalIndex=False):
        self.check_global(useGlobalIndex)
        return self.types.get(i, 0)

    def getChannelName(self, i, useGlobalIndex=False):
        self.check_global(useGlobalIndex)
        return self.names.get(i, f"Channel {i}")

    def getChannelColor(self, i, useGlobalIndex=False):
        self.check_global(useGlobalIndex)
        return self.colors.get(i, 0)

    def getTargetFxTrack(self, i, useGlobalIndex=False):
        self.check_global(useGlobalIndex)
        return self.targets.get(i, 0)

    def setTargetFxTrack(self, i, mixer, useGlobalIndex=False):
        self.check_global(useGlobalIndex)
        self.targets[i] = mixer

    def getRecEventId(self, i, useGlobalIndex=False):
        self.check_global(useGlobalIndex)
        return i << 16  # REC_ItemRange event IDs per channel

    def setGridBit(self, i, position, value, useGlobalIndex=False):
        self.check_global(useGlobalIndex)
        self.grid[(self.patterns.current, i, position)] = value
