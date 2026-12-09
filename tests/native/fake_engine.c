// FL's engine for the open_hook scenario (run.sh builds it as FLEngine_x64.dylib): FL's open of a file the user chose
// (anchor project_open_ui; run.sh writes the anchors file with this function's offset and first 16 bytes). It reads the
// file through `fake_reading` (the scenario looks at the backups then) and answers `fake_result`: 1 opened, 0 the user
// kept the project that was open.
#include <stdint.h>

__attribute__((visibility("default"))) void (*fake_reading)(const void *path);
__attribute__((visibility("default"))) uint64_t fake_result = 1;

__attribute__((visibility("default"), optnone)) uint64_t fake_open(void *self, const void *path, uint64_t flags) {
    if (fake_reading) fake_reading(path);
    return fake_result;
}
