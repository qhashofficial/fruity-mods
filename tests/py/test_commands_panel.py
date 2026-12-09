"""Commands for the chain panel: a mixer channel with its effect slots, slot actions, hints, change events."""
import os
import runpy
import unittest

from flmods import commands, protocol
from flmods.dispatch import reply_bytes

from .fakes import API_9C3D65, CommandsTest, fl_script, make_fl, midi

FL_MIDI = "/Applications/FL Studio 2026.app/Contents/Resources/FL/Shared/Python/Lib/midi.py"


class MixerTrackTest(CommandsTest):
    def setUp(self):
        super().setUp()
        m, p = self.fl.mixer, self.fl.plugins
        m.names[3], m.colors[3] = "KICK", API_9C3D65
        m.volumes[3], m.pans[3], m.dbs[3] = 0.8, -0.25, 0.0
        m.routes = {(3, 0), (3, 7), (4, 3)}
        p.names[3, 0] = "Fruity Limiter"
        p.names[3, 2] = "Fruity Delay 3"
        self.mute_0 = m.getTrackPluginId(3, 0) + midi.REC_Plug_Mute
        self.fl.general.rec[self.mute_0] = 1  # slot 0 on; slot 2 reads 0, off

    def test_mixer_track(self):
        r = self.run_cmd({"cmd": "mixer_track", "track": 3})
        self.assertEqual(r["slots"][0], {"name": "Fruity Limiter", "on": True})
        self.assertIsNone(r["slots"][1])
        self.assertEqual(r["slots"][2], {"name": "Fruity Delay 3", "on": False})
        self.assertEqual(r["routes"], [0, 7])
        self.assertEqual(len(r["slots"]), 10)
        self.assertEqual({k: r[k] for k in ("i", "name", "color", "vol", "pan", "db")},
                         {"i": 3, "name": "KICK", "color": 0x653D9C, "vol": 0.8, "pan": -0.25, "db": 0.0})
        self.assertNotIn("routes_next", r)
        self.assertIn((self.mute_0, 0, midi.REC_GetValue), self.fl.general.rec_calls)

    def test_mixer_track_fits(self):
        # worst case: long non-ASCII names, a full page of 3-digit routes, floats as FL gives them
        m = self.fl.mixer
        self.fl.plugins.names = {(3, s): "ü" * 60 for s in range(10)}
        m.names[3], m.track_count, m.routes = "ü" * 60, 500, {(3, dst) for dst in range(100, 499)}
        m.volumes[3], m.pans[3], m.dbs[3] = 0.800000011920929, -0.20000000298023224, -2.0999999046325684
        m.seps[3] = -0.30000001192092896
        data = reply_bytes(self.d, {"id": 1000001, "cmd": "mixer_track", "track": 3})
        self.assertLessEqual(len(data), protocol.MAX_SYSEX)
        reply = protocol.decode(data)
        self.assertTrue(reply["ok"], reply)
        self.assertEqual({s["name"] for s in reply["result"]["slots"]}, {"ü" * 6})

    def test_mixer_track_dock_side(self):
        self.assertEqual(self.run_cmd({"cmd": "mixer_track", "track": 3})["dock"], 1)
        self.fl.mixer.docks[3] = 2  # docked right, as Sync mode's bus
        self.assertEqual(self.run_cmd({"cmd": "mixer_track", "track": 3})["dock"], 2)

    def test_mixer_track_stereo_sep(self):
        self.fl.mixer.seps[3] = -0.25
        r = self.run_cmd({"cmd": "mixer_track", "track": 3})
        self.assertEqual(r["ss"], -0.25)

    def test_mixer_track_routes_are_paged(self):
        m, page = self.fl.mixer, commands.ROUTES_PAGE
        m.track_count, m.routes = 60, {(3, dst) for dst in range(5, 45)}
        first = self.run_cmd({"cmd": "mixer_track", "track": 3})
        self.assertEqual(first["routes"], list(range(5, 5 + page)))
        rest = self.run_cmd({"cmd": "mixer_track", "track": 3, "routes_from": first["routes_next"]})
        self.assertEqual(rest["routes"], list(range(5 + page, 45)))
        self.assertNotIn("routes_next", rest)

    def test_fader_at_zero_gives_db_null(self):
        self.fl.mixer.dbs[3] = float("-inf")  # JSON has no -inf: the mod could not parse the reply
        data = reply_bytes(self.d, {"id": 1000001, "cmd": "mixer_track", "track": 3})
        self.assertNotIn(b"Infinity", data)
        self.assertIsNone(protocol.decode(data)["result"]["db"])


class SlotCommandsTest(CommandsTest):
    def test_slot_open(self):
        self.run_cmd({"cmd": "slot_open", "track": 3, "slot": 2})
        self.assertEqual(self.fl.mixer.calls, [("focusEditor", (3, 2))])

    def test_slot_enable_uses_plugin_id(self):
        self.fl.mixer.plugin_ids[3, 2] = 4242
        self.fl.plugins.names[3, 2] = "Fruity Delay 3"
        flags = midi.REC_Control | midi.REC_UpdateControl
        for on in (False, True):
            self.run_cmd({"cmd": "slot_enable", "track": 3, "slot": 2, "on": on})
            self.assertEqual(self.fl.general.rec_calls[-1], (4242 + midi.REC_Plug_Mute, int(on), flags))
            self.assertIs(self.run_cmd({"cmd": "mixer_track", "track": 3})["slots"][2]["on"], on)

    def test_slot_enable_refuses_an_empty_slot(self):
        reply = self.d.handle({"id": 1, "cmd": "slot_enable", "track": 3, "slot": 5, "on": True})
        self.assertEqual(reply["error"], "ValueError: slot 5 of mixer track 3 is empty")
        self.assertEqual(self.fl.general.rec_calls, [])

    def test_slot_pick(self):
        self.run_cmd({"cmd": "slot_pick", "track": 3, "slot": 4})
        self.assertEqual(self.fl.mixer.calls, [("setTrackNumber", (3,))])
        self.assertEqual(self.fl.ui.calls, [("showWindow", (midi.widMixer,))])


class HintTest(CommandsTest):
    def test_hint(self):
        self.run_cmd({"cmd": "hint", "text": "Mods: Create bus"})
        self.assertEqual(self.fl.ui.calls, [("setHintMsg", ("Mods: Create bus",))])

    def test_hint_get_exists_only_after_dev_on(self):
        self.fl.ui.returns["getHintMsg"] = "Sync mode on"
        self.assertEqual(self.d.handle({"id": 1, "cmd": "hint_get"})["error"], "unknown command: hint_get")
        self.run_cmd({"cmd": "dev_on"})
        self.assertEqual(self.run_cmd({"cmd": "hint_get"}), {"text": "Sync mode on"})
        self.fl.ui.returns["getHintMsg"] = "ü" * 300
        reply = protocol.decode(reply_bytes(self.d, {"id": 1000001, "cmd": "hint_get"}))
        self.assertEqual(reply["result"], {"text": "ü" * 24})


class GridTest(CommandsTest):
    def test_grid_set_exists_only_after_dev_on(self):
        msg = {"cmd": "grid_set", "pattern": 4, "channel": 28, "steps": [0, 4]}
        self.assertEqual(self.d.handle({"id": 1, **msg})["error"], "unknown command: grid_set")
        self.run_cmd({"cmd": "dev_on"})
        self.run_cmd(msg)
        self.assertEqual(self.fl.patterns.current, 4)
        self.assertEqual(self.fl.channels.grid, {(4, 28, 0): 1, (4, 28, 4): 1})


class PlayTest(CommandsTest):
    def test_play_starts_and_stops_only_after_dev_on(self):
        self.assertEqual(self.d.handle({"id": 1, "cmd": "play", "on": True})["error"], "unknown command: play")
        self.run_cmd({"cmd": "dev_on"})
        self.fl.transport.returns["isPlaying"] = 0
        self.run_cmd({"cmd": "play", "on": True})
        self.fl.transport.returns["isPlaying"] = 1
        self.run_cmd({"cmd": "play", "on": True})  # already playing: no second start (start() toggles in FL)
        self.run_cmd({"cmd": "play", "on": False})
        self.assertEqual([c[0] for c in self.fl.transport.calls if c[0] in ("start", "stop")], ["start", "stop"])


class MixerDirtyEventsTest(unittest.TestCase):
    """FL's OnDirtyMixerTrack calls reach the mod as mixer_dirty events, sent from OnIdle."""

    def setUp(self):
        self.fl = make_fl()

    def events(self):
        return [protocol.decode(data) for data in self.fl.device.sent]

    def test_dirty_events_coalesced(self):
        with fl_script(self.fl) as script:
            for i in (3, 3, 5):
                script.OnDirtyMixerTrack(i)
            script.OnIdle()
            script.OnIdle()
        self.assertEqual(self.events(), [{"event": "mixer_dirty", "tracks": [3, 5]}])

    def test_many_dirty_tracks_go_out_a_page_per_idle(self):
        with fl_script(self.fl) as script:
            for i in range(40, 0, -1):
                script.OnDirtyMixerTrack(i)
            script.OnDirtyMixerTrack(-1)  # FL: every track changed
            for _ in range(3):
                script.OnIdle()
        self.assertEqual([e["tracks"] for e in self.events()], [[-1, *range(1, 32)], list(range(32, 41))])


@unittest.skipUnless(os.path.exists(FL_MIDI), "FL Studio 2026 not installed")
class FakeMidiTest(unittest.TestCase):
    def test_constants_are_fls(self):
        fl = runpy.run_path(FL_MIDI)
        for name in (n for n in vars(midi) if not n.startswith("_")):
            self.assertEqual(getattr(midi, name), fl[name], name)


if __name__ == "__main__":
    unittest.main()
