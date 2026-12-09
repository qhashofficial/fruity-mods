# Splice Browser

Splice Browser puts a SPLICE tab in FL's Browser, after FL's own tabs and yours. The tab shows Splice's own
**Splice Sounds** plug-in where the Browser's content goes: sign in once, then search, preview and drag samples into FL
as you would drag files from the Finder.

![FL's Browser tabs with SPLICE selected, Splice's mark as its icon](../images/splice-tab-logo.png)

The tab carries Splice's mark, in the colours FL gives its own tab icons. The mark comes from the installed Splice Sounds
plug-in each time FL runs; without it the tab shows FL's cart.

## Use it

| Action | Does |
|---|---|
| Click the SPLICE tab | shows Splice Sounds in the Browser, the way FL's own tabs show their content |
| Control + S | opens the tab with the keyboard in Splice; a hidden Browser is shown first |
| Control + S again, from Splice | back to the tab you were on, the keyboard back in FL |
| Drag a sample out of Splice | drops it on the Playlist or the Channel rack, as a file from the Finder would |
| **Mods > Splice Browser > Open Splice Browser** | the same as Control + S |
| **Mods > Splice Browser > Search with Sound** (Control + Shift + S) | Splice's Search with Sound hears FL's master for one capture (below) |
| **Mods > Splice Browser > Reload Splice Sounds** | loads the plug-in again |

Splice fills the Browser's area and follows its size. Drag the Browser's edge or resize FL's window and Splice's page
lays itself out again, a frame after the Browser (the page lays itself out in its own process); nothing of it ever
shows outside the Browser. SPLICE shares the Browser's width with the other tabs, so switching tabs never resizes the
Browser. For a width of its own, turn on **SPLICE keeps its own Browser width**.

With the keyboard in Splice, Space and Backspace outside its search field are FL's: Space starts and stops FL, and the
keyboard stays in Splice. A click anywhere in FL, its plug-in windows included, gives the keyboard back to FL. In an
empty project Space starts at the song's start wherever the marker is: FL does that without the mod too (a song ends
where its last clip ends, and FL plays a marker past the end from the start).

## Signing in

Splice Sounds is Splice's plug-in: its sign-in page and your account are Splice's. The first time, macOS may ask
whether FL Studio may use one of Splice's keychain items. That item holds Splice's sign-in; the mod never reads it.

## Previews

Previews play through FL's mixer, on the track chosen as **Preview mixer track** in FL's Audio settings (the master
unless you chose another), the track FL's own Browser previews use. They run on FL's tempo and position, given to
Splice for every piece of audio FL mixes. When FL loops, a preview plays on instead of starting again. That track's and
the master's volume, mute and effects apply to them. They are never in an export; a recording of that track or of the
master holds them, as it holds FL's own Browser previews. They need FL's audio running: with no audio device in FL,
there are no previews. **Preview volume** sets their level before FL's mixer.

This way of playing previews has not run in an FL yet.

## Search with Sound

Splice can search for sounds that fit what you are making. It listens through Splice's own Listener plug-in, and Splice
Browser runs that plug-in for you: you don't put it on a track, and nothing is added to your project.

1. **Mods > Splice Browser > Search with Sound** (or Control + Shift + S).
2. Wait until Splice's panel says the Listener is connected.
3. Press play in FL. Splice records 1 to 8 bars of your master; stop FL when you have enough.

From the command until the recording is done, Splice's own previews are kept out of FL (a playback that was already
running when you ran it is left alone), so Splice hears only your music.
When the recording is done the Listener is gone again and costs nothing. Run the command again to stop it early, or for
the next search.

In the settings (Search with Sound) you can keep the Listener connected whenever the SPLICE tab is shown: then Splice
records every time FL starts playing while its panel is empty, as it does in other DAWs with the Listener on the master,
and what it records is sent to Splice. Or turn it off, for example when you keep the Listener in your project yourself.

The Listener comes with Splice Sounds (install both from the Splice app).

## Settings

| Setting | Default | What it does |
|---|---|---|
| SPLICE tab | on | The tab in FL's Browser. Applies the next time FL starts. |
| Tab icon | Splice logo | Splice's own mark, read from the installed Splice Sounds plug-in, or one of FL's icons: Cart, Box or Waveform. FL shows it when its tabs show icons. Without the plug-in's file the tab shows FL's cart. |
| Load Splice Sounds | When FL starts | When FL starts: the tab opens at once. When the tab is first opened: FL starts lighter. |
| SPLICE keeps its own Browser width | off | Off, SPLICE shares the Browser's width with the other tabs; on, it remembers its own. |
| Preview volume | 100 % | 100, 75, 50 or 25 %, before FL's mixer; the Preview mixer track's own volume comes after it. |
| Unload when hidden for | Never | Frees the plug-in after 5 or 30 minutes on other tabs; it loads again when you open the tab. |
| Search with Sound | When I ask | When I ask: the command connects Splice's Listener for one capture. While the SPLICE tab is shown: it stays connected and Splice records each time FL starts playing. Off: when you keep the Listener in your project. |
| Reload Splice Sounds | | Loads the plug-in again, for example after an update. |
| Open Splice Browser / back | Control + S | The shortcut. |
| Search with Sound | Control + Shift + S | The shortcut. |

## When Splice Sounds isn't there or doesn't load

| The tab shows | Do |
|---|---|
| Splice Sounds isn't installed. | **Open Splice** opens Splice's app (or splice.com when the app isn't installed) to install it. |
| Splice's page: "This beta version has expired." | Update Splice Sounds in Splice's app, then **Mods > Splice Browser > Reload Splice Sounds**. |
| Splice Sounds could not be loaded (a number). | **Try again**. |
| Splice Sounds did not finish loading last time. | FL closed while it was loading. **Load** tries again. |

## What the mod never does

It hosts Splice's plug-in the way any host hosts a plug-in, and nothing more. It doesn't read Splice's files,
keychain or web storage, doesn't script or click in Splice's page, doesn't talk to Splice's servers, and saves nothing
of Splice in your project.
