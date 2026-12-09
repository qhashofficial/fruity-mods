"""Fake `plugins` module: the plugin and parameter names a test puts in effect slots and channels."""


class Plugins:
    def __init__(self):
        self.names = {}  # (mixer track, slot) or (channel, -1) -> plugin name; every other one is empty
        self.params = {}  # the same keys -> the plugin's parameter names

    @staticmethod
    def check_global(slotIndex, useGlobalIndex):
        if slotIndex == -1 and useGlobalIndex is not True:
            raise ValueError("a channel's plugin is asked for with useGlobalIndex=True")

    def isValid(self, index, slotIndex=-1, useGlobalIndex=False):
        self.check_global(slotIndex, useGlobalIndex)
        return (index, slotIndex) in self.names

    def getPluginName(self, index, slotIndex=-1, userName=False, useGlobalIndex=False):
        self.check_global(slotIndex, useGlobalIndex)
        return self.names[index, slotIndex]

    def getParamCount(self, index, slotIndex=-1, useGlobalIndex=False):
        self.check_global(slotIndex, useGlobalIndex)
        return len(self.params.get((index, slotIndex), []))

    def getParamName(self, paramIndex, index, slotIndex=-1, useGlobalIndex=False):
        self.check_global(slotIndex, useGlobalIndex)
        return self.params[index, slotIndex][paramIndex]
