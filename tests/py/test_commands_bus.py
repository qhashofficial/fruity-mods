"""Commands for buses and Convert: bus routing, a channel's mixer target, pattern names."""
import unittest

from flmods import protocol
from flmods.dispatch import reply_bytes

from .fakes import API_9C3D65, CommandsTest


class BusRoutingTest(CommandsTest):
    def setUp(self):
        super().setUp()
        self.fl.mixer.routes = {(4, 0), (4, 7), (5, 9)}  # 4 plays to Master and sends to 7; 5 only to 9

    def test_bus_route_moves_master_children_only(self):
        """Unplugged from Master, plugged into the bus; 5 doesn't play to Master: left alone (no doubled signal)."""
        result = self.run_cmd({"cmd": "bus_route", "children": [4, 5], "bus": 13})
        m = self.fl.mixer
        self.assertEqual(m.routes, {(4, 7), (5, 9), (4, 13)})
        self.assertEqual(result, {"skipped": [5]})
        self.assertEqual(m.after_routing_calls, 1)
        # the bus route comes first, so a child never has no output
        self.assertEqual(m.route_calls, [(4, 13, True), (4, 0, False)])

    def test_bus_unroute_restores_bus_children_only(self):
        self.run_cmd({"cmd": "bus_route", "children": [4, 5], "bus": 13})
        m = self.fl.mixer
        m.route_calls.clear()
        result = self.run_cmd({"cmd": "bus_unroute", "children": [4, 5], "bus": 13})
        self.assertEqual(m.routes, {(4, 7), (5, 9), (4, 0)})  # 5 never was on the bus: it keeps playing only to 9
        self.assertEqual(result, {"skipped": [5]})
        self.assertEqual(m.after_routing_calls, 2)
        self.assertEqual(m.route_calls, [(4, 0, True), (4, 13, False)])

    def test_nothing_skipped(self):
        self.fl.mixer.routes = {(4, 0), (5, 0)}
        self.assertEqual(self.run_cmd({"cmd": "bus_route", "children": [4, 5], "bus": 13}), {"skipped": []})
        self.assertEqual(self.run_cmd({"cmd": "bus_unroute", "children": [4, 5], "bus": 13}), {"skipped": []})
        self.assertEqual(self.fl.mixer.routes, {(4, 0), (5, 0)})


class ConvertHelpersTest(CommandsTest):
    def test_channel_info(self):
        ch = self.fl.channels
        ch.names[43], ch.colors[43], ch.targets[43] = "Saw Bass", API_9C3D65, 12
        self.assertEqual(self.run_cmd({"cmd": "channel_info", "channel": 43}),
                         {"name": "Saw Bass", "color": 0x653D9C, "mixer": 12})

    def test_channel_route(self):
        self.run_cmd({"cmd": "channel_route", "channel": 43, "mixer": 30})
        self.assertEqual(self.fl.channels.targets, {43: 30})

    def test_pattern_name(self):
        self.fl.patterns.names[3] = "Drums"
        self.assertEqual(self.run_cmd({"cmd": "pattern_name", "pattern": 3}), {"name": "Drums"})

    def test_long_names_are_cut_to_fit(self):
        self.fl.channels.names[1] = self.fl.patterns.names[1] = "ü" * 300
        for msg in ({"cmd": "channel_info", "channel": 1}, {"cmd": "pattern_name", "pattern": 1}):
            reply = protocol.decode(reply_bytes(self.d, {"id": 1000001, **msg}))
            self.assertEqual(reply["result"]["name"], "ü" * 24, msg)


if __name__ == "__main__":
    unittest.main()
