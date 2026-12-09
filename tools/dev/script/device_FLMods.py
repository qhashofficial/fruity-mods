# name=FL Mods
# supportedDevices=FL Mods
"""FL Mods: runs the native mod's commands with FL's scripting API.

Commands arrive as SysEx on the "FL Mods" MIDI input (see flmods/protocol.py); replies and events go
back with device.midiOutSysex to the "FL Mods" output. Bind the input to this script once in F10.
FL runs scripts in a subinterpreter: no ctypes, no file writes, print goes to View > Script output."""
import types

import channels
import device
import general
import midi
import mixer
import patterns
import playlist
import plugins
import transport
import ui

from flmods import commands, protocol
from flmods.dispatch import Dispatcher, reply_bytes

dispatcher = Dispatcher(types.SimpleNamespace(
    channels=channels, device=device, general=general, midi=midi, mixer=mixer, patterns=patterns, playlist=playlist,
    plugins=plugins, transport=transport, ui=ui))
commands.register(dispatcher)


def OnInit():
    print("FL Mods: script ready")
    device.midiOutSysex(protocol.encode({"event": "script_ready", **commands.hello(dispatcher, {})}))


def OnSysEx(event):
    msg = protocol.decode(bytes(event.sysex))
    if msg is None:
        return
    event.handled = True
    device.midiOutSysex(reply_bytes(dispatcher, msg))


def OnDirtyMixerTrack(index):
    dispatcher.dirty.add(index)


def OnRefresh(flags):
    if flags & midi.HW_Dirty_Mixer_Controls:  # a mixer volume, pan or other control moved
        dispatcher.controls_dirty = True


def OnIdle():
    event = commands.mixer_dirty_event(dispatcher)
    if event:
        device.midiOutSysex(protocol.encode(event))
    if dispatcher.controls_dirty:  # once for any number of moves since the last idle call
        dispatcher.controls_dirty = False
        device.midiOutSysex(protocol.encode({"event": "controls_dirty"}))
