// A Fruity Mods mod: a command with a menu item that shows a setting in a bubble, and a log line per opened project.
#include "fruitymods.h"

static const FMHost *host;

static void hello(void *ctx, int track) {
    char greeting[256];
    size_t n = host->setting_string(host, "template.greeting", greeting, sizeof greeting);
    host->bubble(host, n > 0 && n < sizeof greeting ? greeting : "Hello");  // unset, or too long for the buffer
}

static void project_opened(void *ctx, FMEvent event, const char *path) {
    host->log(host, FM_LOG_INFO, path ? path : "a new project");
}

int fm_mod_main(const FMHost *h) {
    host = h;
    host->command(host, "hello", "Show the greeting", hello, 0);
    host->menu_item(host, "Say hello", "hello", 0, 0);
    host->on(host, FM_EVENT_PROJECT_OPENED, project_opened, 0);
    return 0;
}
