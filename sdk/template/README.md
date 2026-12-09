# Template mod

Copy this folder, set your mod's id in `mod.json` (`[a-z][a-z0-9_]{1,23}`; the installed folder must carry the same
name) and its name, then build and install, here for the id `hello`:

```
make SDK=<the SDK's folder>        # builds hello.dylib from every .c file here; SDK defaults to ..
dest="$HOME/Library/Application Support/Fruity Mods/mods/hello"
mkdir -p "$dest" && cp mod.json hello.dylib "$dest/"
```

Start FL with mods from the Fruity Mods app. `Mods > <name> > Say hello` shows the greeting from
`Mods > Settings… > <name>`. Setting keys start with the id (`hello.greeting` after renaming `template.greeting`, in
`mod.json` and `template.c`). See `../README.md` for the rules and `../docs/manifest.md` for every field.
