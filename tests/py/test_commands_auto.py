"""Commands for the track header knobs and the automation chooser: a parameter's name and value text, a track's
devices and their parameters, and the notice when mixer controls move."""
import unittest

from flmods import commands, protocol
from flmods.dispatch import reply_bytes

from .fakes import CommandsTest, fl_script, make_fl, midi

VOLUME_3 = 0x70C01FC0  # mixer track 3's volume


class EventTextTest(CommandsTest):
    def test_event_text(self):
        # FL formats a raw value, the one processRECEvent reads (mixer.getEventValue's 0..2**30 scale is another)
        m = self.fl.mixer
        m.event_names[VOLUME_3] = "Insert 3 - Volume"
        self.fl.general.rec[VOLUME_3] = 9000
        m.event_texts[VOLUME_3, 9000] = "-5.6 dB"
        r = self.run_cmd({"cmd": "event_text", "event": VOLUME_3})
        self.assertEqual(r, {"name": "Insert 3 - Volume", "text": "-5.6 dB"})
        self.assertEqual(self.fl.general.rec_calls, [(VOLUME_3, 0, midi.REC_GetValue)])  # read, nothing written

    def test_event_text_is_cut_to_fit(self):
        m = self.fl.mixer
        m.event_names[VOLUME_3] = m.event_texts[VOLUME_3, 0] = "ü" * 300
        reply = protocol.decode(reply_bytes(self.d, {"id": 1000001, "cmd": "event_text", "event": VOLUME_3}))
        self.assertEqual(reply["result"], {"name": "ü" * 24, "text": "ü" * 24})


class AutoDevicesTest(CommandsTest):
    def setUp(self):
        super().setUp()
        self.fl.channels.names[7] = "Synth Bass"
        self.fl.plugins.names[3, 0] = "Fruity Limiter"
        self.fl.plugins.names[3, 4] = "Reverb 2"

    def test_auto_devices(self):
        r = self.run_cmd({"cmd": "auto_devices", "channel": 7, "mixer": 3})
        self.assertEqual(r["devices"], [{"kind": "mixer", "name": "Mixer channel"}, {"kind": "channel", "name": "Synth Bass"},
                                        {"kind": "slot", "slot": 0, "name": "Fruity Limiter"},
                                        {"kind": "slot", "slot": 4, "name": "Reverb 2"}])

    def test_auto_devices_bus(self):
        r = self.run_cmd({"cmd": "auto_devices", "channel": -1, "mixer": 3})
        self.assertEqual([d["kind"] for d in r["devices"]], ["mixer", "slot", "slot"])

    def test_auto_devices_are_cut_to_fit(self):
        self.fl.channels.names[7] = "ü" * 300
        self.fl.plugins.names = {(3, s): "ü" * 300 for s in range(commands.SLOTS)}
        data = reply_bytes(self.d, {"id": 1000001, "cmd": "auto_devices", "channel": 7, "mixer": 3})
        devices = protocol.decode(data)["result"]["devices"]
        self.assertEqual(len(devices), 12)
        self.assertEqual(devices[0], {"kind": "mixer", "name": "Mixer channel"})  # the mod's own label stays whole
        self.assertEqual({d["name"] for d in devices[1:]}, {"ü" * 6})


class AutoParamsTest(CommandsTest):
    def params(self, msg):
        return self.run_cmd({"cmd": "auto_params", **msg})

    def test_auto_params_mixer(self):
        self.assertEqual(self.params({"kind": "mixer", "mixer": 3}),
                         {"params": [[0x70C01FC0, "Volume"], [0x70C01FC1, "Pan"], [0x70C01FC2, "Stereo separation"]],
                          "next": None})

    def test_auto_params_slot(self):
        p = self.fl.plugins
        p.names[3, 4], p.params[3, 4] = "Reverb 2", ["Wet", "", "Size"]
        self.assertEqual(self.params({"kind": "slot", "mixer": 3, "slot": 4}),
                         {"params": [[0x70C48000, "Wet"], [0x70C48002, "Size"]], "next": None})
        # a slot emptied after auto_devices: no parameters, not an error (one error loses the whole menu)
        self.assertEqual(self.params({"kind": "slot", "mixer": 3, "slot": 5}), {"params": [], "next": None})

    def test_auto_params_channel(self):
        p = self.fl.plugins
        p.names[7, -1], p.params[7, -1] = "3x Osc", ["Cutoff", "Resonance"]
        r = self.params({"kind": "channel", "channel": 7})
        self.assertEqual(r["params"][:4], [[0x70000, "Volume"], [0x70001, "Pan"], [0x70004, "Pitch"], [0x78000, "Cutoff"]])
        # "from" counts the plugin's parameters: Volume, Pan and Pitch come only with the first page
        self.assertEqual(self.params({"kind": "channel", "channel": 7, "from": 1}),
                         {"params": [[0x78001, "Resonance"]], "next": None})
        # a channel without a plugin (a sampler): its own three
        self.assertEqual([name for _, name in self.params({"kind": "channel", "channel": 8})["params"]],
                         ["Volume", "Pan", "Pitch"])

    def test_auto_params_pages(self):
        p = self.fl.plugins
        names = [f"Parameter {n} ü" for n in range(4240)]
        p.names[3, 4], p.params[3, 4] = "Big synth", names
        got, k = [], 0
        while k is not None:
            data = reply_bytes(self.d, {"id": 1000001, "cmd": "auto_params", "kind": "slot", "mixer": 3, "slot": 4,
                                        "from": k})
            self.assertLessEqual(len(data), protocol.MAX_SYSEX)
            reply = protocol.decode(data)
            self.assertTrue(reply["ok"], reply)
            got += reply["result"]["params"]
            nxt = reply["result"]["next"]
            self.assertTrue(nxt is None or nxt > k, (k, nxt))  # every page moves on
            k = nxt
        self.assertEqual([name for _, name in got], names)
        self.assertEqual(len({event for event, _ in got}), len(names))

    def test_a_long_parameter_name_is_cut_so_a_page_moves_on(self):
        p = self.fl.plugins
        p.names[3, 4], p.params[3, 4] = "Odd plugin", ["ü" * 1000, "Size"]
        data = reply_bytes(self.d, {"id": 1000001, "cmd": "auto_params", "kind": "slot", "mixer": 3, "slot": 4})
        self.assertEqual(protocol.decode(data)["result"],
                         {"params": [[0x70C48000, "ü" * commands.PARAM_NAME_MAX], [0x70C48001, "Size"]], "next": None})

    def test_unknown_kind_is_an_error(self):
        reply = self.d.handle({"id": 1, "cmd": "auto_params", "kind": "tempo"})
        self.assertEqual(reply["error"], "ValueError: unknown device kind: tempo")


class ControlsDirtyTest(unittest.TestCase):
    """FL's OnRefresh with HW_Dirty_Mixer_Controls reaches the mod as one controls_dirty event, sent from OnIdle."""

    def setUp(self):
        self.fl = make_fl()

    def events(self):
        return [protocol.decode(data) for data in self.fl.device.sent]

    def test_refresh_controls_event_once(self):
        with fl_script(self.fl) as script:
            for _ in range(2):
                script.OnRefresh(midi.HW_Dirty_Mixer_Controls)
            for _ in range(2):
                script.OnIdle()
        self.assertEqual(self.events(), [{"event": "controls_dirty"}])

    def test_refresh_other_flags_send_nothing(self):
        with fl_script(self.fl) as script:
            script.OnRefresh(midi.HW_Dirty_Names)
            script.OnIdle()
        self.assertEqual(self.events(), [])


if __name__ == "__main__":
    unittest.main()
