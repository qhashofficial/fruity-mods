"""The script's dispatcher (flmods.dispatch) and its FL entry points (device_FLMods.py's OnInit and OnSysEx) on fake FL
modules."""
import contextlib
import io
import types
import unittest

from flmods import commands, protocol
from flmods.dispatch import Dispatcher, reply_bytes

from .fakes import fl_script, make_fl


class DispatchTest(unittest.TestCase):
    def setUp(self):
        self.fl = make_fl()
        self.d = Dispatcher(self.fl)
        commands.register(self.d)

    def test_hello(self):
        self.assertEqual(self.d.handle({"id": 1, "cmd": "hello"}),
                         {"id": 1, "ok": True, "result": {"api": 42, "mixer_tracks": 31, "playlist_tracks": 500}})

    def test_status(self):
        self.fl.general.changed = 1
        self.fl.general.title = "Sandbox"
        self.assertEqual(self.d.handle({"id": 2, "cmd": "status"})["result"], {"changed": True, "title": "Sandbox"})
        self.fl.general.changed = 0
        self.assertIs(self.d.handle({"id": 3, "cmd": "status"})["result"]["changed"], False)

    def test_unknown_command(self):
        self.assertEqual(self.d.handle({"id": 4, "cmd": "nope"}),
                         {"id": 4, "ok": False, "error": "unknown command: nope"})

    def test_handler_exception_becomes_an_error_reply(self):
        def boom(d, msg):
            raise RuntimeError("boom")
        self.d.register("boom", boom)
        self.assertEqual(self.d.handle({"id": 5, "cmd": "boom"}),
                         {"id": 5, "ok": False, "error": "RuntimeError: boom"})

    def test_oversize_reply_becomes_reply_too_large(self):
        self.d.register("names", lambda d, msg: {"names": [f"Track {i}" for i in range(500)]})
        self.assertEqual(protocol.decode(reply_bytes(self.d, {"id": 6, "cmd": "names"})),
                         {"id": 6, "ok": False, "error": "reply too large"})

    def test_settings_are_stored(self):
        values = {"ableton_mode": True, "bus_name_template": "BUS {n}"}
        self.assertTrue(self.d.handle({"id": 7, "cmd": "settings", "values": values})["ok"])
        self.assertEqual(self.d.settings, values)

    def test_echo(self):
        self.assertEqual(self.d.handle({"id": 8, "cmd": "echo", "pad": "Bas ü"})["result"], {"pad": "Bas ü"})

    def test_ui_exists_only_after_dev_on(self):
        self.assertEqual(self.d.handle({"id": 9, "cmd": "ui", "fn": "escape"})["error"], "unknown command: ui")
        self.assertEqual(self.fl.ui.calls, [])
        self.assertTrue(self.d.handle({"id": 10, "cmd": "dev_on"})["ok"])
        self.assertEqual(self.d.handle({"id": 11, "cmd": "ui", "fn": "escape"}),
                         {"id": 11, "ok": True, "result": {"value": None}})
        self.assertEqual(self.fl.ui.calls, [("escape", ())])

    def test_ui_passes_args_and_result_and_refuses_other_functions(self):
        self.d.handle({"id": 1, "cmd": "dev_on"})
        self.fl.ui.returns["getFocused"] = True
        self.assertEqual(self.d.handle({"id": 2, "cmd": "ui", "fn": "getFocused", "args": [5]})["result"],
                         {"value": True})
        self.assertTrue(self.d.handle({"id": 3, "cmd": "ui", "fn": "globalTransport", "args": [80, 1]})["ok"])
        self.assertEqual(self.fl.transport.calls, [("globalTransport", (80, 1))])
        self.assertFalse(self.d.handle({"id": 4, "cmd": "ui", "fn": "openEventEditor"})["ok"])
        self.assertTrue(self.d.handle({"id": 5, "cmd": "ui", "fn": "scrollWindow", "args": [2, 1, 1]})["ok"])
        self.assertEqual(self.fl.ui.calls, [("getFocused", (5,)), ("scrollWindow", (2, 1, 1))])


class ScriptEntryTest(unittest.TestCase):
    """device_FLMods.py as FL runs it, with the fakes in place of FL's modules."""

    def test_script_ready_then_replies_to_our_sysex_only(self):
        fl = make_fl()
        with fl_script(fl) as script:
            with contextlib.redirect_stdout(io.StringIO()) as out:
                script.OnInit()
            self.assertIn("ready", out.getvalue())
            self.assertEqual(protocol.decode(fl.device.sent[0]),
                             {"event": "script_ready", "api": 42, "mixer_tracks": 31, "playlist_tracks": 500})

            ours = types.SimpleNamespace(sysex=protocol.encode({"id": 3, "cmd": "echo", "pad": "Bas ü"}), handled=False)
            script.OnSysEx(ours)
            self.assertTrue(ours.handled)
            self.assertEqual(protocol.decode(fl.device.sent[1]), {"id": 3, "ok": True, "result": {"pad": "Bas ü"}})

            foreign = types.SimpleNamespace(sysex=b"\xF0\x7E\x7F\x06\x01\xF7", handled=False)
            script.OnSysEx(foreign)
            self.assertFalse(foreign.handled)
            self.assertEqual(len(fl.device.sent), 2)

    def test_commands_get_fls_patterns_and_plugins_modules(self):
        fl = make_fl()
        fl.patterns.names[3] = "Drums"
        fl.plugins.names[1, 0] = "Fruity Limiter"
        with fl_script(fl) as script:
            for msg in ({"id": 1, "cmd": "pattern_name", "pattern": 3}, {"id": 2, "cmd": "mixer_track", "track": 1}):
                script.OnSysEx(types.SimpleNamespace(sysex=protocol.encode(msg), handled=False))
        first, second = (protocol.decode(b) for b in fl.device.sent)
        self.assertEqual(first, {"id": 1, "ok": True, "result": {"name": "Drums"}})
        self.assertEqual(second["result"]["slots"][0]["name"], "Fruity Limiter", second)
