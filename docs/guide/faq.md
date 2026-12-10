# FAQ

**Does Fruity Mods change FL Studio?**
No. FL's app on disk stays as Image-Line shipped it. The mods load into the FL that the Fruity Mods app starts, and
FL's own icon keeps starting plain FL.

**Can I run my usual FL and FL with mods at the same time?**
Yes. They are two separate FL processes with the same settings, plug-ins and projects. Only one FL with mods runs at a
time. If you open one project in both and save in both, the last save wins.

**Do projects saved with mods open in plain FL?**
Yes. Fruity Mods saves nothing of its own format: routing, names, colors and groups that Sync Workflow sets are FL's
own data. ARA edits sit inside the plug-in's state and need FL with mods to play.

**Which FL Studio versions work?**
FL Studio 2026, build 26.2.0.5708, on Apple Silicon. Windows and Intel Macs aren't supported.

**FL updated itself and the mods stopped working.**
Every FL build needs its own support. Plain FL works as before; FL with mods waits for a Fruity Mods release for that
build. See [Troubleshooting](troubleshooting.md).

**Does it touch FL's licence or registration?**
No. Fruity Mods never reads or changes anything about FL's licensing. You need your own FL licence.

**Does it send anything over the network?**
Only update checks and downloads from the project's GitHub releases. No telemetry.

**Can I use one mod without the others?**
Yes. Each mod is separate: install only the ones you want from **Library**, or switch the others off there.
ARA2 Support works without Sync Workflow.

**Why isn't Sync Workflow in Library?**
It is a nightly mod, still in development. Turn on **Nightly mods** in the app's Settings (under Updates) and it shows
in **Library > Available**, marked **Nightly**.

**Does Sync Workflow slow FL down or add latency?**
It adds no latency to the audio. The knobs and meters draw inside FL's own paint, in about a millisecond per frame.

**What happens to my mixer when I turn Sync mode off?**
Nothing. FL keeps the routing as it is, and behaves as plain FL until you turn Sync mode on again.

**Is undo safe?**
Each action is one step in FL's history, Sync's follow-ups included. Command + Z undoes it whole.

**Can I write my own mod?**
Yes, in C with the [SDK](../../sdk/README.md): one header, a template and the manifest format. Your mod is a folder
with `mod.json` and a dylib.

**Is it open source?**
Not yet: the source of the platform, the app and the first-party mods is public, but they have no open-source licence
yet. The SDK is MIT.

**Does the SPLICE tab need a Splice account?**
Splice Sounds is Splice's plug-in: searching and downloading need your Splice account, signed in on its own page in
the tab. The mod adds the tab and hosts the plug-in; it never sees your account.
