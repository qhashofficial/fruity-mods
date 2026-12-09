"""Commands the native mod sends to the script. Each takes (dispatcher, msg) and returns a dict.

Colors on the wire are FL's native BGR (0x00BBGGRR), as in the mod's model; FL's API uses 0xAARRGGBB."""
import math

from . import protocol

# Dev only: UI driving the mod may pass through (dialogs, focus, windows), nothing else.
UI_FUNCTIONS = frozenset({"isInPopupMenu", "down", "up", "left", "right", "enter", "escape",
                          "setFocused", "showWindow", "hideWindow", "getFocused", "scrollWindow",
                          "verZoom", "horZoom", "getSnapMode", "setSnapMode"})


def hello(d, msg):
    fl = d.fl
    return {"api": fl.general.getVersion(), "mixer_tracks": fl.mixer.trackCount(),
            "playlist_tracks": fl.playlist.trackCount()}


def status(d, msg):
    return {"changed": bool(d.fl.general.getChangedFlag()), "title": d.fl.general.getProjectTitle()}


def settings(d, msg):
    d.settings = dict(msg["values"])
    return {}


def echo(d, msg):
    return {"pad": msg.get("pad")}


def slot_plugin(d, msg):
    """The name of the plug-in in a mixer slot as FL shows it ("" when empty)."""
    m, s, plugins = int(msg["mixer"]), int(msg["slot"]), d.fl.plugins
    return {"name": plugins.getPluginName(m, s) if plugins.isValid(m, s) else ""}


def transport(d, msg):
    """FL's transport for a mod (the ARA plug-in's playback requests): "start", "stop", "locate" to "seconds"."""
    t, action = d.fl.transport, msg["action"]
    if action == "start" and not t.isPlaying():
        t.start()
    elif action == "stop" and t.isPlaying():
        t.stop()
    elif action == "locate":
        t.setSongPos(int(float(msg["seconds"]) * 1000), getattr(d.fl.midi, "SONGLENGTH_MS", 0))
    return {"playing": bool(t.isPlaying())}


def channel_params(d, msg):
    """Dev: a channel's volume (0..1, 0.78 = 0 dB), pan and pitch as FL's script API gives them."""
    ch, c, out = d.fl.channels, int(msg["channel"]), {}
    for key, call in (("volume", lambda: ch.getChannelVolume(c, 0, True)), ("volume_db", lambda: ch.getChannelVolume(c, 1, True)),
                      ("pan", lambda: ch.getChannelPan(c, True)), ("pitch", lambda: ch.getChannelPitch(c, 0, True))):
        try:
            out[key] = call()
        except Exception as e:  # noqa: BLE001 (an older API: the value is left out)
            out[key] = f"n/a: {e}"
    return out


def dev_on(d, msg):
    d.register("channel_params", channel_params)
    d.register("ui", ui)
    d.register("hint_get", hint_get)
    d.register("grid_set", grid_set)
    d.register("song_pos", song_pos)
    d.register("play", play)
    return {}


def play(d, msg):
    """Dev: FL's transport started ("on": true) or stopped; answers whether it plays."""
    t = d.fl.transport
    if bool(msg["on"]) != bool(t.isPlaying()):
        t.start() if msg["on"] else t.stop()
    return {"playing": bool(t.isPlaying())}


def song_pos(d, msg):
    """Dev: the song position in absolute ticks; sets it first when "ticks" is given."""
    t, mode = d.fl.transport, d.fl.midi.SONGLENGTH_ABSTICKS
    if "ticks" in msg:
        t.setSongPos(int(msg["ticks"]), mode)
    return {"ticks": t.getSongPos(mode)}


def grid_set(d, msg):
    """Dev: steps of a channel switched on in a pattern (the step sequencer), to give tests a pattern that
    plays several instruments."""
    d.fl.patterns.jumpToPattern(int(msg["pattern"]))
    for step in msg["steps"]:
        d.fl.channels.setGridBit(int(msg["channel"]), int(step), 1, True)
    return {}


def ui(d, msg):
    fn = msg.get("fn")
    if fn == "globalTransport":
        module = d.fl.transport
    elif fn in UI_FUNCTIONS:
        module = d.fl.ui
    else:
        raise ValueError(f"ui function not allowed: {fn}")
    return {"value": getattr(module, fn)(*msg.get("args", []))}


def swap_rb(color):
    """FL's API color (0xAARRGGBB, negative when alpha is set) <-> FL's native BGR; alpha is dropped."""
    return (color & 0xFF) << 16 | color & 0xFF00 | (color >> 16) & 0xFF


CUTS = (24, 12, 6, 0)  # text lengths tried in turn until a reply fits in one SysEx message


def fits(msg, result):
    try:
        protocol.encode({"id": msg.get("id"), "ok": True, "result": result})
    except ValueError:
        return False
    return True


def fit(msg, result, *texts):
    """result, with each text (holder, key) cut to the CUTS lengths in turn until the reply fits."""
    for n in CUTS:
        if fits(msg, result):
            break
        for holder, key in texts:
            holder[key] = holder[key][:n]
    return result


PAGE = 8  # tracks per mixer_tracks reply: a full page of ordinary tracks fits one message


def mixer_tracks(d, msg):
    m = d.fl.mixer
    first = int(msg.get("first", 1))
    last = min(first + min(int(msg.get("count", PAGE)), PAGE), m.trackCount())
    tracks = [{"i": i, "name": m.getTrackName(i), "color": swap_rb(m.getTrackColor(i)),
               "to_master": bool(m.getRouteSendActive(i, 0))} for i in range(first, last)]
    return fit(msg, {"tracks": tracks}, *((t, "name") for t in tracks))


SLOTS = 10  # effect slots per mixer track
ROUTES_PAGE = 32  # destinations per mixer_track reply; "routes_next" is where the next page starts


def mixer_track(d, msg):
    """A mixer track as the chain panel and the state dump see it. Slot "on" reads REC_Plug_Mute as 1 = on
    (slot_enable writes it the same way; the polarity is to be confirmed once on a real slot)."""
    fl = d.fl
    m, i = fl.mixer, int(msg["track"])
    routes = [dst for dst in range(int(msg.get("routes_from", 0)), m.trackCount())
              if dst != i and m.getRouteSendActive(i, dst)]
    slots = [{"name": fl.plugins.getPluginName(i, s, True) or fl.plugins.getPluginName(i, s),  # FL's mixer shows the slot's own name
              "on": fl.general.processRECEvent(m.getTrackPluginId(i, s) + fl.midi.REC_Plug_Mute, 0,
                                               fl.midi.REC_GetValue) != 0}
             if fl.plugins.isValid(i, s) else None for s in range(int(msg.get("slots", SLOTS)))]  # as many as FL shows (its "+")
    db = m.getTrackVolume(i, 1)
    r = {"i": i, "name": m.getTrackName(i), "color": swap_rb(m.getTrackColor(i)), "vol": m.getTrackVolume(i),
         "pan": m.getTrackPan(i), "ss": m.getTrackStereoSep(i), "dock": m.getTrackDockSide(i),
         "db": db if math.isfinite(db) else None,  # a fader at zero is -inf dB, not JSON
         "routes": routes[:ROUTES_PAGE], "slots": slots}
    if len(routes) > ROUTES_PAGE:
        r["routes_next"] = routes[ROUTES_PAGE]
    return fit(msg, r, (r, "name"), *((slot, "name") for slot in slots if slot))


def slot_open(d, msg):
    d.fl.mixer.focusEditor(int(msg["track"]), int(msg["slot"]))
    return {}


def slot_enable(d, msg):
    fl, track, slot = d.fl, int(msg["track"]), int(msg["slot"])
    if not fl.plugins.isValid(track, slot):
        raise ValueError(f"slot {slot} of mixer track {track} is empty")
    fl.general.processRECEvent(fl.mixer.getTrackPluginId(track, slot) + fl.midi.REC_Plug_Mute,
                               1 if msg["on"] else 0,  # 1 = on, as mixer_track reads it
                               fl.midi.REC_Control | fl.midi.REC_UpdateControl)
    return {}


def slot_pick(d, msg):
    """For an empty slot: the mixer, showing that track; the mod's hint names the slot."""
    d.fl.mixer.setTrackNumber(int(msg["track"]))
    d.fl.ui.showWindow(d.fl.midi.widMixer)
    return {}


def hint(d, msg):
    d.fl.ui.setHintMsg(msg["text"])
    return {}


def hint_get(d, msg):
    r = {"text": d.fl.ui.getHintMsg()}
    return fit(msg, r, (r, "text"))


DIRTY_PAGE = 32  # mixer tracks per mixer_dirty event


def mixer_dirty_event(d):
    """The next mixer_dirty event, or None. -1 sorts first; tracks beyond a page wait for the next event."""
    tracks = sorted(d.dirty)[:DIRTY_PAGE]
    if not tracks:
        return None
    d.dirty.difference_update(tracks)
    return {"event": "mixer_dirty", "tracks": tracks}


def mixer_routes(d, msg):
    m, src = d.fl.mixer, int(msg["track"])
    return {"to": [dst for dst in range(m.trackCount()) if dst != src and m.getRouteSendActive(src, dst)]}


def mixer_route_map(d, msg):
    """Every mixer track's destinations from `first` on, as many tracks as fit one reply: {"first", "routes": [[dst…]…],
    "next" (absent after the last track)}. Sync mode reads the whole routing before and after Create bus and Remove bus."""
    m = d.fl.mixer
    first, count = int(msg.get("first", 0)), m.trackCount()
    r = {"first": first, "routes": []}
    for src in range(first, count):
        dsts = [dst for dst in range(count) if dst != src and m.getRouteSendActive(src, dst)]
        r["routes"].append(dsts)
        if not fits(msg, r):
            r["routes"].pop()
            if not r["routes"]:  # one track alone is too much: its first destinations, so the reader still moves on
                r["routes"].append(dsts[:ROUTES_PAGE])
                src += 1
            r["next"] = src
            break
    return r


def mixer_inputs(d, msg):
    """The mixer tracks that send into this one (Sync mode deletes a strip only when nothing does)."""
    m, dst = d.fl.mixer, int(msg["track"])
    return {"from": [src for src in range(m.trackCount()) if src != dst and m.getRouteSendActive(src, dst)]}


def mixer_set(d, msg):
    m, t = d.fl.mixer, int(msg["track"])
    if "name" in msg:
        m.setTrackName(t, msg["name"])
    if "color" in msg:
        m.setTrackColor(t, swap_rb(int(msg["color"])))
    if "volume" in msg:
        m.setTrackVolume(t, float(msg["volume"]))
    if "pan" in msg:
        m.setTrackPan(t, float(msg["pan"]))
    return {}


def mixer_route(d, msg):
    m = d.fl.mixer
    m.setRouteTo(int(msg["src"]), int(msg["dst"]), bool(msg["on"]))
    m.afterRoutingChanged()
    return {}


def bus_route(d, msg):
    """Each child that plays to Master is unplugged from Master and plugged into the bus; its other routes stay.
    A child that doesn't play to Master is left alone (a bus route would double its signal): "skipped"."""
    return reroute(d.fl.mixer, msg["children"], 0, int(msg["bus"]))


def bus_unroute(d, msg):
    """Each child that plays to the bus plays to Master again instead; its other routes stay. Children not on
    the bus (bus_route skipped them) stay as they are: "skipped"."""
    return reroute(d.fl.mixer, msg["children"], int(msg["bus"]), 0)


def reroute(m, children, old, new):
    """The children routed to `old` are routed to `new` instead; the others are left alone and listed."""
    skipped = []
    for c in map(int, children):
        if not m.getRouteSendActive(c, old):
            skipped.append(c)
            continue
        m.setRouteTo(c, new, True)  # before the old route goes, so a child never has no output
        m.setRouteTo(c, old, False)
    m.afterRoutingChanged()
    return {"skipped": skipped}


def playlist_set(d, msg):
    p, t = d.fl.playlist, int(msg["track"])
    if "name" in msg:
        p.setTrackName(t, msg["name"])
    if "color" in msg:
        p.setTrackColor(t, swap_rb(int(msg["color"])))
    if msg.get("select"):  # dev: only this track selected, as a click on its header does
        p.deselectAll()
        p.selectTrack(t)
        return {"selected": bool(p.isTrackSelected(t))}
    if "mute" in msg:  # dev: the track muted or unmuted as FL's mute switch does
        if bool(p.isTrackMuted(t)) != bool(msg["mute"]):
            p.muteTrack(t)
        return {"muted": bool(p.isTrackMuted(t))}
    return {}


# Channels are global Channel rack indices (as clips and notes store them), hence useGlobalIndex=True.
def channel_types(d, msg):
    # Channel rack types (midi.CT_*: 0 sampler, 2 plugin, 4 audio clip, 5 automation clip, ...)
    ch = d.fl.channels
    return {"types": {str(c): ch.getChannelType(int(c), True) for c in msg["channels"]}}


def channel_info(d, msg):
    ch, c = d.fl.channels, int(msg["channel"])
    r = {"name": ch.getChannelName(c, True), "color": swap_rb(ch.getChannelColor(c, True)),
         "mixer": ch.getTargetFxTrack(c, True)}
    return fit(msg, r, (r, "name"))


def channel_route(d, msg):
    d.fl.channels.setTargetFxTrack(int(msg["channel"]), int(msg["mixer"]), True)
    return {}


def pattern_name(d, msg):
    r = {"name": d.fl.patterns.getPatternName(int(msg["pattern"]))}
    return fit(msg, r, (r, "name"))


def undo_info(d, msg):
    g = d.fl.general
    return {"count": g.getUndoHistoryCount(), "pos": g.getUndoHistoryPos(), "last": g.getUndoHistoryLast()}


# Event IDs are FL's (midi.py, REC_*). From mixer track 64 on they pass 2**31: FL's functions take them unsigned.
def event_text(d, msg):
    """A parameter's name and its value as FL writes it. FL's getEventIDValueString formats a raw value, the one
    processRECEvent reads (mixer.getEventValue's 0..2**30 scale is another); reading changes nothing."""
    fl, event = d.fl, int(msg["event"])
    value = fl.general.processRECEvent(event, 0, fl.midi.REC_GetValue)
    r = {"name": fl.mixer.getEventIDName(event), "text": fl.mixer.getEventIDValueString(event, value)}
    return fit(msg, r, (r, "name"), (r, "text"))


def auto_devices(d, msg):
    """What a track's parameters belong to: its mixer channel, its instrument channel (a bus has none: channel < 0)
    and each loaded effect slot of the mixer channel."""
    fl, c, m = d.fl, int(msg["channel"]), int(msg["mixer"])
    devices = [{"kind": "mixer", "name": "Mixer channel"}]
    if c >= 0:
        devices.append({"kind": "channel", "name": fl.channels.getChannelName(c, True)})
    devices += [{"kind": "slot", "slot": s, "name": fl.plugins.getPluginName(m, s)}
                for s in range(SLOTS) if fl.plugins.isValid(m, s)]
    return fit(msg, {"devices": devices}, *((device, "name") for device in devices[1:]))


PARAM_NAME_MAX = 64  # a plugin parameter's name is cut to this, so a page always holds at least one


def auto_params(d, msg):
    """A device's automatable parameters as [event, name], as many as fit one reply. "from" counts the plugin's
    parameters (the device's own come with the first page); "next" is where the next page starts, None at the end.
    Plugin parameters without a name are left out; an empty slot or a channel without a plugin has none."""
    fl, kind, start = d.fl, msg["kind"], int(msg.get("from", 0))
    midi, plugins = fl.midi, fl.plugins
    if kind == "mixer":
        base = fl.mixer.getTrackPluginId(int(msg["mixer"]), 0)
        own = [[base + midi.REC_Mixer_Vol, "Volume"], [base + midi.REC_Mixer_Pan, "Pan"],
               [base + midi.REC_Mixer_SS, "Stereo separation"]]
        plugin = first = None
    elif kind == "channel":
        c = int(msg["channel"])
        base = fl.channels.getRecEventId(c, True)
        own = [[base + midi.REC_Chan_Vol, "Volume"], [base + midi.REC_Chan_Pan, "Pan"],
               [base + midi.REC_Chan_Pitch, "Pitch"]]
        plugin, first = (c, -1, True), base + midi.REC_Chan_Plugin_First
    elif kind == "slot":
        m, s = int(msg["mixer"]), int(msg["slot"])
        own, plugin, first = [], (m, s), fl.mixer.getTrackPluginId(m, s) + midi.REC_Plug_Plugin_First
    else:
        raise ValueError(f"unknown device kind: {kind}")
    count = plugins.getParamCount(*plugin) if plugin and plugins.isValid(*plugin) else 0
    params = own if start == 0 else []
    r = {"params": params, "next": max(count, 9999)}  # as wide as the final "next" can be: null or a number <= count
    for p in range(start, count):
        name = plugins.getParamName(p, *plugin)[:PARAM_NAME_MAX]
        if name:
            params.append([first + p, name])
            if not fits(msg, r):
                params.pop()
                r["next"] = p
                return r
    r["next"] = None
    return r


def register(d):
    for fn in (hello, status, settings, echo, dev_on, mixer_tracks, mixer_track, mixer_routes, mixer_route_map, mixer_inputs, mixer_set, mixer_route,
               bus_route, bus_unroute, slot_open, slot_enable, slot_pick, hint, playlist_set, channel_types, channel_info,
               channel_route, pattern_name, undo_info, event_text, auto_devices, auto_params, transport, slot_plugin):
        d.register(fn.__name__, fn)
