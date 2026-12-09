"""Runs the mod's commands. Every request gets a reply; nothing here raises into FL."""
from . import protocol


class Dispatcher:
    def __init__(self, fl):
        self.fl = fl  # FL's modules: channels, device, general, midi, mixer, patterns, playlist, plugins, transport, ui
        self.settings = {}
        self.handlers = {}
        self.dirty = set()  # mixer tracks changed since the last mixer_dirty event (FL's -1 = every track)
        self.controls_dirty = False  # a mixer control moved since the last controls_dirty event

    def register(self, cmd, fn):
        """fn(dispatcher, msg) returns the reply's result, a dict."""
        self.handlers[cmd] = fn

    def handle(self, msg: dict) -> dict:
        reply = {"id": msg.get("id")}
        fn = self.handlers.get(msg.get("cmd"))
        if fn is None:
            return reply | {"ok": False, "error": f"unknown command: {msg.get('cmd')}"}
        try:
            return reply | {"ok": True, "result": fn(self, msg)}
        except Exception as e:  # the mod gets the error instead of waiting for a timeout
            return reply | {"ok": False, "error": f"{type(e).__name__}: {e}"}


def reply_bytes(dispatcher: Dispatcher, msg: dict) -> bytes:
    reply = dispatcher.handle(msg)
    try:
        return protocol.encode(reply)
    except ValueError:
        return protocol.encode({"id": reply["id"], "ok": False, "error": "reply too large"})
