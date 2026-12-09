# Porting Fruity Mods

Draft. It describes the target architecture; parts marked **planned** are not in the tree yet. Today Fruity Mods runs
on macOS on Apple Silicon only, and the maintainers are not building another target. This page is for whoever does.

A target is `<os>-<arch>`: `macos-arm64` (built), `macos-x64`, `windows-x64`, `windows-arm64`. A port touches four
places and nothing else:

| You add | Where | Interface | Done when |
|---|---|---|---|
| a CPU | `platform/hook/arch/<arch>/` | `platform/hook/arch.h` | `conf_arch` passes |
| an operating system | `platform/os/<os>/` | `platform/os/os.h` | `conf_os` passes |
| FL's compiler on that OS | `platform/fl/abi/` | `platform/fl/abi.h` | `conf_flabi` passes |
| FL's controls as OS views | `platform/fl/vcl_<os>.*` | `platform/fl/native_view.h` | the smoke checklist |
| FL builds | `platform/anchors/<target>/`, `platform/maps/<target>/` | [anchors.md](anchors.md) | the verifier and the smoke checklist |
| the launcher and the manager | `launcher/<os>/`, `app/` | below | the command-line tests |

The portable code (`platform/core`, `hook`, `fl`, `ui`) includes no OS header, and a test fails the build when it
does. You should not need to edit it. When you do, that is a gap in an interface: open an issue first.

## Before you write code

Three facts decide whether a port is possible. Establish them on your target and write them down in your first pull
request, as a section of this page.

1. **How the library gets into FL before FL's engine runs.** On macOS the launcher starts FL with
   `DYLD_INSERT_LIBRARIES`; FL's entitlements allow it (`tools/fl_check.sh` checks). FL binds its form handlers by
   name when it creates its forms, so method hooks must be in place before FL's engine library runs. FL's files on
   disk stay untouched: no patched executable, no library dropped into FL's folder.
2. **FL's compiler.** FL's Mac engine is Free Pascal: `tools/rtti_map.py` reads its class tables, and
   `platform/fl/abi/fpc.c` knows its strings. Which compiler builds FL for your OS, how it lays out a string, a class
   and a method table, and whether FL's functions follow the C calling convention of your target: nobody here has
   looked. Teach `rtti_map.py` your binary format and compare its output with the Mac's map: the published method
   names are your landmarks for every anchor.
3. **What FL's controls are to the OS.** On the Mac each FL control has an `NSView`. The platform needs the mapping
   both ways.

Never read, map or change anything to do with FL's licensing, on any OS. `rtti_map.py` skips those names on purpose.

## `arch.h` (planned)

```c
/* platform/hook/arch.h: machine code for one CPU. The hook registry, the trampoline and the one-hook rule are
 * portable (hook/inline_hook.c); this is all they ask. */
#include <stddef.h>
#include <stdint.h>

/* Bytes an inline hook overwrites at the start of a function: 16 on arm64 (ldr x16, #8; br x16; the address). */
size_t fm_arch_patch_size(void);
/* How many leading bytes of `code` can move to a trampoline unchanged: whole instructions, at least the patch size.
 * 0 when a PC-relative instruction or a branch is among them: that function can't be hooked. */
size_t fm_arch_relocatable(const uint8_t *code, size_t available);
/* Writes a jump to `destination` into `out` (patch-size bytes). */
void fm_arch_encode_jump(uint8_t *out, const void *destination);
```

An anchor's signature is the first bytes of its function, at least the patch size. A CPU with variable-length
instructions needs a length decoder for the second function.

## `abi.h` (planned)

```c
/* platform/fl/abi.h: how FL's compiler lays out what the platform touches. */
#include <stddef.h>
#include <stdint.h>

/* A constant FL string for UTF-8 text: FL's functions take it, FL never frees or changes it. Cached per text. */
const void *fm_flabi_const_string(const char *utf8);
/* FL's string as UTF-8 into `buffer`; returns the bytes needed. NULL is FL's empty string. */
size_t fm_flabi_string_utf8(const void *fl_string, char *buffer, size_t capacity);
/* The code-pointer slot of a published method, located by the RTTI map (the record's offset in the engine image).
 * NULL unless the record there names `method` and points at `code_offset`: a map from another build is never used. */
void **fm_flabi_method_slot(const void *engine_base, uint64_t entry_offset, const char *method, uint64_t code_offset);
```

The platform calls FL through C function pointer types. Check that on your target; where FL's convention differs
(hidden result pointers, `Self`), the accessor in `platform/fl` gets a per-target shim, in a file named for the target.

## `os.h` (planned)

Strings are UTF-8. Functions returning `int` answer 1 for done, 0 for failed. Unless a comment says otherwise, calls
come from FL's main thread.

```c
/* platform/os/os.h: what the portable platform asks of the operating system. */
#include <stddef.h>
#include <stdint.h>

typedef void (*fm_os_fn)(void *ctx);

/* ---- identity ---- */
const char *fm_os_target(void);    /* "macos-arm64" */
int fm_os_host_is_fl(void);        /* this process is FL Studio itself, not a helper it started */
const char *fm_os_fl_build(void);  /* as FL's About box shows it, "26.2.0.5708"; "unknown" */
int fm_os_pid(void);
void fm_os_keep_children_clean(void);  /* FL's child processes (plug-in scanner, bridges) start without the library */

/* ---- folders: no trailing separator, valid while the process runs ---- */
const char *fm_os_support_dir(void);   /* $FLMODS_SUPPORT_DIR, else the user's Fruity Mods folder */
const char *fm_os_log_dir(void);       /* $FLMODS_LOG_DIR, else the user's log folder */
const char *fm_os_platform_dir(void);  /* the folder of the loaded platform library */

/* ---- files ---- */
int fm_os_mkdirs(const char *dir);
int fm_os_read_file(const char *path, void **bytes, size_t *size);  /* the caller frees *bytes */
int fm_os_write_atomic(const char *path, const void *bytes, size_t size);  /* a reader sees the old file or the new */
int fm_os_remove(const char *path);
int fm_os_list_dir(const char *dir, void (*each)(void *ctx, const char *name, int is_dir), void *ctx);
int fm_os_file_stamp(const char *path, uint64_t *size, int64_t *modified_ns);
int fm_os_copy_file(const char *from, const char *to);  /* a clone where the file system has one */
typedef struct fm_os_file_lock fm_os_file_lock;
fm_os_file_lock *fm_os_lock_file(const char *path);  /* exclusive across processes; waits */
void fm_os_unlock_file(fm_os_file_lock *lock);
typedef struct fm_os_watch fm_os_watch;
fm_os_watch *fm_os_watch_dir(const char *dir, fm_os_fn changed, void *ctx);  /* `changed` runs on the main thread */

/* ---- libraries and images ---- */
typedef struct fm_os_library fm_os_library;
fm_os_library *fm_os_library_open(const char *path, char *error, size_t error_size);
void *fm_os_library_symbol(fm_os_library *library, const char *name);
/* Calls `loaded` once for the image whose file is named `file_name`: at once when it is in the process already, else
 * on the thread that loads it, before FL creates its forms. */
typedef void (*fm_os_image_fn)(void *ctx, const void *base, const char *path);
void fm_os_on_image(const char *file_name, fm_os_image_fn loaded, void *ctx);

/* ---- this process's memory ---- */
size_t fm_os_page_size(void);
int fm_os_write_data(void *at, const void *bytes, size_t size);  /* into a read-only data page (a method table) */
int fm_os_write_code(void *at, const void *bytes, size_t size);  /* into code; the instruction cache is flushed */
void *fm_os_alloc_code(const void *bytes, size_t size);          /* an executable copy, for a trampoline; NULL */

/* ---- threads and time ---- */
int fm_os_is_main_thread(void);
void fm_os_main_async(fm_os_fn fn, void *ctx);  /* from any thread but the audio thread */
/* A wake-up for the main thread that the audio thread may raise: no lock, no allocation; raises merge. */
typedef struct fm_os_signal fm_os_signal;
fm_os_signal *fm_os_signal_new(fm_os_fn on_main, void *ctx);
void fm_os_signal_raise(fm_os_signal *signal);
typedef struct fm_os_timer fm_os_timer;
fm_os_timer *fm_os_timer_start(double seconds, int repeats, fm_os_fn fn, void *ctx);
void fm_os_timer_stop(fm_os_timer *timer);
typedef struct fm_os_mutex fm_os_mutex;
fm_os_mutex *fm_os_mutex_new(void);
void fm_os_mutex_lock(fm_os_mutex *mutex);
void fm_os_mutex_unlock(fm_os_mutex *mutex);
int64_t fm_os_now_ns(void);                         /* monotonic */
void fm_os_wall_time(char *buffer, size_t size);    /* local time for a log line, to the millisecond */

/* ---- the shell: what the platform shows outside FL's own controls ---- */
typedef struct {
    uint32_t size;                          /* bytes of this struct */
    const char *section, *title, *shortcut; /* section NULL: the platform's own items; shortcut is shown, never fired */
    int32_t checked, enabled, separator, header;
} fm_os_menu_item;
typedef struct {
    int (*count)(void *ctx);
    void (*item)(void *ctx, int index, fm_os_menu_item *out);  /* asked each time the menu opens */
    void (*pick)(void *ctx, int index);
    void (*highlight)(void *ctx, int index);                   /* -1: none; the platform writes FL's hint bar */
} fm_os_menu_model;
void fm_os_menu_install(const char *title, const fm_os_menu_model *model, void *ctx);  /* stays when FL rebuilds its menu */
void fm_os_alert(const char *text);                   /* a message box that doesn't block the caller */
void fm_os_bubble(const char *text, double seconds);  /* a note near the pointer; takes no click and no focus */
void fm_os_badge(const char *text);                   /* marks the modded FL (the Dock's badge); may do nothing */
typedef struct {
    uint32_t size;
    uint32_t character;  /* the key's character, lower case */
    uint32_t keys;       /* FM_KEY_* of fruitymods.h */
    int32_t repeat;
} fm_os_key;
/* Keys on their way to FL: `key` returns 1 to take one. Not asked while a modal window is up or a text field has the
 * keyboard. */
void fm_os_on_key(int (*key)(void *ctx, const fm_os_key *event), void *ctx);
uint32_t fm_os_keys_held(void);      /* FM_KEY_* held now */
void fm_os_pointer(int *x, int *y);  /* screen pixels */
struct fm_settings_pages;            /* ui/settings_model.h: the mods, their states, each page's rows and values */
void fm_os_settings_show(const struct fm_settings_pages *pages);
void fm_os_open_manager(void);       /* brings the Fruity Mods app forward, starting it when needed */
/* Requests from the manager app to this FL ("open-project" with a path), delivered on the main thread. */
void fm_os_on_request(void (*request)(void *ctx, const char *name, const char *text), void *ctx);
```

## `native_view.h` (planned)

```c
/* platform/fl/native_view.h: FL's controls as the OS's views. */
#include <stddef.h>

void *fm_flos_control_view(void *control);  /* the OS view (an NSView, a window handle) FL shows `control` in; NULL */
void *fm_flos_view_control(void *view);     /* FL's control behind one of FL's views; NULL for a view that isn't FL's */
size_t fm_flos_control_name(void *view, char *buffer, size_t capacity);  /* "<class>:<name>"; the bytes needed */
int fm_flos_open_project(const char *path);  /* FL's own open of a file: FL asks about unsaved changes itself */
```

## The launcher and the manager (planned)

The manager's logic is `FruityModsKit` (Swift, Foundation only). Its OS calls sit behind one protocol:

```swift
public protocol HostOS {
    var target: String { get }                                        // "macos-arm64"
    func paths(home: URL, env: [String: String]) -> Paths             // support, logs, where apps live
    func flInstalls(in searchDirs: [URL]) -> [FLApp]                  // each with its build and its engine's sha256
    func launch(fl: FLApp, platformLibrary: URL, env: [String: String], project: String?) throws
    func processPath(_ pid: Int32) -> String?
    func activate(_ pid: Int32)
    func requestOpen(_ pid: Int32, project: String)                   // reaches fm_os_on_request in that FL
    func withFileLock<T>(_ url: URL, _ body: () throws -> T) rethrows -> T
    func unpack(_ archive: URL, to folder: URL) throws
}
```

`launch` is the launcher contract: FL starts as a new process beside any plain FL, with the platform library loaded
before FL's engine runs, `FLMODS_SUPPORT_DIR` (and `FLMODS_OPEN_PROJECT`) in its environment, on the user's own FL
profile. Where the OS has no environment switch for that, a small helper executable in `launcher/<os>/` does it.

A frontend on another OS does not have to be Swift. The command line (`fruitymods setup | list | install | remove |
enable | disable | launch | update | uninstall`, each with `--json`) is the contract: build a window over it, or
implement the same commands and pass `tests/shared_cases.json` and the command-line test script.

## Conformance tests (planned)

They need no FL and run from CMake on every target (`ctest`), and from `make test` on macOS.

| Suite | Checks |
|---|---|
| `conf_abi` | the SDK header as C99, C11 and C++17; `FMHost`'s layout against `tests/sdk_layout.txt`; a mod exports `fm_mod_main` alone |
| `conf_arch` | hooks on fixture functions: the replacement runs, the original runs through the trampoline, a second hook is refused, a prologue that can't move is refused, a patch across a page edge |
| `conf_os` | every function above in a temporary folder: atomic write under a reader, the lock across two processes, the watcher, library and symbol lookup, the image callback, data and code writes, main-thread order, the signal from a second thread, timers, the menu and settings models without a screen |
| `conf_flabi` | a fixture engine in your compiler's layout: string round trip, method lookup, the slot swap and its refusal on a wrong map |
| `conf_core` | the gate on `tests/shared_cases.json`, load order, settings merge, anchors accepted and refused |

The Windows and x64 stubs compile and fail `conf_os` and `conf_arch`. The CI job that runs them is allowed to fail;
your port turns it green and removes the allowance.

## Smoke checklist in a real FL

Conformance proves the layers. FL proves the port. With a build of your target and anchors for your FL build:

1. FL starts from the manager; plain FL still starts from its own icon; FL's files have the checksums they had.
2. The log says `anchors loaded for FL <build>: N ok, 0 refused` and `RTTI map loaded`.
3. With no mod: the Mods menu, Settings…, the badge; FL otherwise behaves as plain FL.
4. The SDK template loads: its menu item shows its bubble, its setting changes in the manager and applies in FL.
5. Radial Tools opens its ring in the Playlist and the Piano roll and switches the tool.
6. A setting changed in the manager while FL runs applies at once; quitting FL removes its run-state file.
7. For each first-party mod you ship on the target: its guide in `docs/guide/`, start to end.

Put the results in your pull request. A port without step 1's checksums is not reviewed.

## Order that worked for macOS

The loader and a mod on the SDK first, with no hook at all. Then the image callback, the RTTI map and one method
hook. Then anchors and one inline hook. Then paint. Each of those is useful alone and reviewable alone.
