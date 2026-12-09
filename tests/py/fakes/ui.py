"""Fake `ui` and `transport` modules: make_fl gives each its own Recorder."""


class Recorder:
    """Fake ui and transport modules: records every call, returns what the test put in `returns`."""

    def __init__(self):
        self.calls = []
        self.returns = {}

    def __getattr__(self, name):
        def call(*args):
            self.calls.append((name, args))
            return self.returns.get(name)
        return call
