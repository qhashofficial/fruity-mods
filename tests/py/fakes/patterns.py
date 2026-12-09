"""Fake `patterns` module: pattern names and the current pattern."""


class Patterns:
    def __init__(self):
        self.names = {}
        self.current = 1

    def jumpToPattern(self, index):
        self.current = index

    def getPatternName(self, index):
        return self.names.get(index, f"Pattern {index}")
