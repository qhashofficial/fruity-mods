"""Fake FL Studio scripting modules for tests, with the FL functions the script uses."""
import contextlib
import importlib
import sys
import types
import unittest
from unittest import mock

from flmods import commands
from flmods.dispatch import Dispatcher

from . import channels, device, general, midi, mixer, patterns, playlist, plugins, ui

# FL's API gives and takes colors as 0xAARRGGBB, a negative int when alpha is set; the wire carries
# FL's native BGR, as the mod's model does: #9C3D65 is 0x653D9C there.
API_9C3D65 = 0xFF9C3D65 - (1 << 32)


def make_fl():
    """Fresh fakes shaped like the `fl` namespace device_FLMods.py builds from FL's modules."""
    fl = types.SimpleNamespace(channels=channels.Channels(), device=device.Device(), general=general.General(), midi=midi,
                               mixer=mixer.Mixer(), patterns=patterns.Patterns(), playlist=playlist.Playlist(),
                               plugins=plugins.Plugins(), transport=ui.Recorder(), ui=ui.Recorder())
    fl.channels.patterns = fl.patterns  # the step grid is the current pattern's
    return fl


@contextlib.contextmanager
def fl_script(fl):
    """device_FLMods.py as FL loads it, with the fakes in place of FL's modules."""
    with mock.patch.dict(sys.modules, vars(fl)):
        sys.modules.pop("device_FLMods", None)
        yield importlib.import_module("device_FLMods")


class CommandsTest(unittest.TestCase):
    """The script's commands on a dispatcher over fresh fakes."""

    def setUp(self):
        self.fl = make_fl()
        self.d = Dispatcher(self.fl)
        commands.register(self.d)

    def run_cmd(self, msg):
        reply = self.d.handle({"id": 1, **msg})
        self.assertTrue(reply["ok"], reply)
        return reply["result"]
