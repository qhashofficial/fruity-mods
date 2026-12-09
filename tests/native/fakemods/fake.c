// Fake mods on the public SDK for tests/native/loader.m and the fake FL's mods, runstate and engine scenarios. One
// dylib serves every fake mod: what it does depends on host->mod_id. Each start appends "<id> " to <mods dir>/order
// and writes "<id> <fl_build> <major>.<minor>" (and for "fake" its flag, " flag=<n>") into <mod dir>/started; "fails"
// returns 3 before either. "fake" and "fails" register an engine-loaded callback that appends "phase=own " (the run
// state names this mod while it runs, else "phase=other ") to <mod dir>/engine and registers a second one there,
// which appends "again "; "fake" also listens for a project being opened. Built with -DFAKE_NO_ENTRY it has no
// fm_mod_main.
#include "fruitymods.h"
#include <stdio.h>
#include <string.h>
#include <unistd.h>

#ifdef FAKE_NO_ENTRY
__attribute__((visibility("default"))) int fake_not_an_entry(void) { return 0; }
#else
static void hello(void *ctx, int track) {
    const FMHost *host = ctx;
    host->log(host, FM_LOG_INFO, "hello");
}

static void mark(const FMHost *host, const char *word) {
    char path[2048];
    snprintf(path, sizeof path, "%s/engine", host->mod_dir);
    FILE *f = fopen(path, "a");
    if (f) {
        fprintf(f, "%s ", word);
        fclose(f);
    }
}

static void opened(void *ctx, FMEvent event, const char *detail) {}

static void engineAgain(void *ctx) { mark(ctx, "again"); }

static void engineLoaded(void *ctx) {
    const FMHost *host = ctx;
    char path[2048], state[16384] = {0}, want[64];
    snprintf(path, sizeof path, "%s/../../state/run/%d.json", host->mod_dir, getpid());
    FILE *f = fopen(path, "r");
    if (f) {
        fread(state, 1, sizeof state - 1, f);
        fclose(f);
    }
    snprintf(want, sizeof want, "\"loading:%s\"", host->mod_id);
    mark(host, strstr(state, want) ? "phase=own" : "phase=other");
    host->on_engine_loaded(host, engineAgain, ctx);
}

int fm_mod_main(const FMHost *host) {
    if (!strcmp(host->mod_id, "fake") || !strcmp(host->mod_id, "fails")) host->on_engine_loaded(host, engineLoaded, (void *)host);
    if (!strcmp(host->mod_id, "fails")) return 3;
    char path[2048];
    snprintf(path, sizeof path, "%s/../order", host->mod_dir);
    FILE *f = fopen(path, "a");
    if (f) {
        fprintf(f, "%s ", host->mod_id);
        fclose(f);
    }
    int flag = -1;
    if (!strcmp(host->mod_id, "fake")) {
        host->command(host, "hello", "Say hello", hello, (void *)host);
        host->on(host, FM_EVENT_PROJECT_OPENED, opened, NULL);
        host->log(host, FM_LOG_INFO, "started: \xc3\x9cn\xc3\xaf\xe2\x80\xa6");  /* "Ünï…" in UTF-8 */
        flag = host->setting_bool(host, "fake.flag", 0);
    }
    snprintf(path, sizeof path, "%s/started", host->mod_dir);
    f = fopen(path, "w");
    if (f) {
        fprintf(f, "%s %s %d.%d", host->mod_id, host->fl_build, host->abi_major, host->abi_minor);
        if (flag >= 0) fprintf(f, " flag=%d", flag);
        fclose(f);
    }
    return 0;
}
#endif
