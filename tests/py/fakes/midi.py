"""Fake midi module: the FL constants the script uses, copied from FL's own midi.py (checked against it by
tests/py/test_commands_panel.py when FL is installed)."""

# hardware dirty flags
HW_Dirty_Mixer_Controls = 4
HW_Dirty_Names =  16384

# rec events
REC_ItemRange = 0x10000
REC_PluginBase = 0x8000

# event ID's     channels (up to 4096)
REC_Chan_First = 0
REC_Chan_Vol = REC_Chan_First
REC_Chan_Pan = REC_Chan_First + 1
REC_Chan_Pitch = REC_Chan_First + 4

# linked plugin (>0x8000)
REC_Chan_Plugin_First = REC_Chan_First + REC_PluginBase

REC_Plug_First = 0x7000 * REC_ItemRange
REC_Plug_General_First = REC_Plug_First + 0x2000 - 0x100
REC_Plug_Mute = REC_Plug_General_First # mute

# mixer track properties
REC_Mixer_First = REC_Plug_General_First + 0x40
REC_Mixer_Vol = REC_Mixer_First + 0x80; # volume
REC_Mixer_Pan = REC_Mixer_Vol + 1 # pan
REC_Mixer_SS = REC_Mixer_Vol + 2 # stereo separation

# linked plugin (>0x8000)
REC_Plug_Plugin_First = REC_Plug_First + REC_PluginBase

# process flags
REC_UpdateValue = 1 << 0
REC_GetValue = 1 << 1
REC_ShowHint = 1 << 2
REC_UpdatePlugLabel = 1 << 3
REC_UpdateControl = 1 << 4
REC_Store = 1 << 6
REC_SetChanged = 1 << 7
REC_SetTouched = 1 << 8
REC_Init = 1 << 9
REC_InitStore = REC_Init | REC_Store
REC_Control = REC_UpdateValue | REC_ShowHint | REC_InitStore | REC_SetChanged | REC_UpdatePlugLabel | REC_SetTouched # called by the param's control

# show ui
widMixer = 0
