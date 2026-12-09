"""Mixer, Playlist and undo commands the native mod uses to read and change FL state."""
import unittest

from flmods import commands, protocol
from flmods.dispatch import reply_bytes

from .fakes import API_9C3D65, CommandsTest


class MixerCommandsTest(CommandsTest):
    def setUp(self):
        super().setUp()
        m = self.fl.mixer
        m.names = {0: "Master", 1: "KICK", 2: "Wokal główny", 3: "Insert 3"}
        m.colors = {1: 0x112233, 2: API_9C3D65, 3: 0x778899}
        m.routes = {(1, 0), (2, 0), (2, 3)}

    def test_mixer_tracks_page(self):
        r = self.run_cmd({"cmd": "mixer_tracks", "first": 1, "count": 2})
        self.assertEqual(r, {"tracks": [
            {"i": 1, "name": "KICK", "color": 0x332211, "to_master": True},
            {"i": 2, "name": "Wokal główny", "color": 0x653D9C, "to_master": True}]})

    def test_mixer_tracks_page_size_is_capped(self):
        r = self.run_cmd({"cmd": "mixer_tracks", "first": 1, "count": 500})
        self.assertLessEqual(len(r["tracks"]), commands.PAGE)

    def test_full_mixer_tracks_page_fits_one_message(self):
        m = self.fl.mixer
        m.names, m.colors, m.routes = {}, {i: API_9C3D65 for i in range(31)}, set()
        msg = {"id": 1000001, "cmd": "mixer_tracks", "first": 10, "count": 500}
        tracks = protocol.decode(reply_bytes(self.d, msg))["result"]["tracks"]
        self.assertEqual([t["name"] for t in tracks], [f"Insert {i}" for i in range(10, 10 + commands.PAGE)])
        m.names = {i: "ü" * 60 for i in range(31)}
        reply = protocol.decode(reply_bytes(self.d, msg))
        self.assertTrue(reply["ok"], reply)
        self.assertEqual({t["name"] for t in reply["result"]["tracks"]}, {"ü" * 6})

    def test_mixer_routes(self):
        self.assertEqual(self.run_cmd({"cmd": "mixer_routes", "track": 2}), {"to": [0, 3]})

    def test_mixer_route_map(self):
        m = self.fl.mixer
        m.track_count = 5
        self.assertEqual(self.run_cmd({"cmd": "mixer_route_map"}), {"first": 0, "routes": [[], [0], [0, 3], [], []]})
        m.track_count, m.routes = 500, {(s, d) for s in range(1, 499) for d in (0, 498 - s % 7)}
        seen, first, pages = {}, 0, 0
        while first is not None:
            r = self.run_cmd({"cmd": "mixer_route_map", "first": first})
            seen.update({r["first"] + i: dsts for i, dsts in enumerate(r["routes"])})
            first, pages = r.get("next"), pages + 1
        self.assertEqual(len(seen), 500)
        self.assertEqual(seen[3], sorted({0, 498 - 3 % 7}))
        self.assertGreater(pages, 1)

    def test_mixer_inputs(self):
        self.assertEqual(self.run_cmd({"cmd": "mixer_inputs", "track": 3}), {"from": [2]})
        self.assertEqual(self.run_cmd({"cmd": "mixer_inputs", "track": 1}), {"from": []})

    def test_mixer_set_and_route(self):
        self.run_cmd({"cmd": "mixer_set", "track": 3, "name": "BUS 1", "color": 0x653D9C})
        self.assertEqual(self.fl.mixer.names[3], "BUS 1")
        self.assertEqual(self.fl.mixer.colors[3], 0x9C3D65)
        self.run_cmd({"cmd": "mixer_route", "src": 1, "dst": 3, "on": True})
        self.run_cmd({"cmd": "mixer_route", "src": 1, "dst": 0, "on": False})
        self.assertEqual(self.fl.mixer.routes, {(2, 0), (2, 3), (1, 3)})
        self.assertGreaterEqual(self.fl.mixer.after_routing_calls, 2)

    def test_mixer_set_volume_and_pan(self):
        self.run_cmd({"cmd": "mixer_set", "track": 3, "volume": 0.5, "pan": -0.25})
        m = self.fl.mixer
        self.assertEqual((m.volumes, m.pans), ({3: 0.5}, {3: -0.25}))
        self.assertEqual((m.names[3], m.colors[3]), ("Insert 3", 0x778899))

    def test_playlist_set(self):
        self.run_cmd({"cmd": "playlist_set", "track": 7, "name": "BUS 1", "color": 0x653D9C})
        self.assertEqual(self.fl.playlist.names[7], "BUS 1")
        self.assertEqual(self.fl.playlist.colors[7], 0x9C3D65)

    def test_channel_types(self):
        self.fl.channels.types = {0: 2, 1: 0, 43: 5}
        self.assertEqual(self.run_cmd({"cmd": "channel_types", "channels": [1, 43, 0]}),
                         {"types": {"1": 0, "43": 5, "0": 2}})

    def test_undo_info(self):
        self.fl.general.undo = (5, 5, 0)
        self.assertEqual(self.run_cmd({"cmd": "undo_info"}), {"count": 5, "pos": 5, "last": 0})


if __name__ == "__main__":
    unittest.main()
