#!/bin/bash
# The SDK on its own: the template mod builds against sdk/include alone and exports only its entry point, a copy of it
# builds outside the tree, it falls back when a setting doesn't fit its buffer, the header compiles as C++, FMHost only
# grew at its end (tests/sdk_layout.txt is a prefix of the current layout), and the shared cases parse with backup
# folder names that match sha256 of their paths.
# Usage: tests/sdk_build.sh [--record-layout]   (make test-sdk runs it without arguments)
#   --record-layout: after a field was appended to FMHost on purpose, records the new layout in tests/sdk_layout.txt.
# Env: PYTHON (default python3). Prints PASS/FAIL lines, then a total; exit status 0 when all pass.
cd "$(dirname "$0")/.." || exit 1
pass=0 fail=0
ok() { if [ "$1" = 0 ]; then echo "PASS sdk: $2"; pass=$((pass + 1)); else echo "FAIL sdk: $2${3:+: $3}"; fail=$((fail + 1)); fi; }
tmp=$(mktemp -d) && trap 'rm -rf "$tmp"' EXIT

make -s -C sdk/template OUT="$tmp" > "$tmp/make.log" 2>&1
ok $? "template builds" "$(tail -3 "$tmp/make.log")"
dylib=$tmp/template.dylib
exports=$(nm -gU "$dylib" 2>/dev/null | awk '{print $3}' | tr '\n' ' ')
[ "$exports" = "_fm_mod_main " ]; ok $? "template exports _fm_mod_main only" "$exports"
imports=$(nm -u "$dylib" 2>/dev/null | grep -E '^_(FLM|FM)' | tr '\n' ' ')
[ -z "$imports" ]; ok $? "template imports nothing of the platform" "$imports"

# Getting started as the README says: the template copied out of the tree, its id changed, built against the SDK.
cp -R sdk/template "$tmp/hello" && sed -i '' 's/"id": "template"/"id": "hello"/' "$tmp/hello/mod.json"
make -s -C "$tmp/hello" SDK="$PWD/sdk" > "$tmp/hello.log" 2>&1 && [ -f "$tmp/hello/hello.dylib" ]
ok $? "the template copied elsewhere with id hello builds hello.dylib" "$(tail -2 "$tmp/hello.log")"

# The template on a fake host whose greeting is too long for its buffer: it falls back, never shows garbage.
cat > "$tmp/greet.c" <<'C'
#include <stdio.h>
#include <string.h>
#include "fruitymods.h"
static FMTrackCallback run; static void *runCtx; static char said[512];
static size_t tooLong(const FMHost *h, const char *k, char *b, size_t c) { return 300; }
static void bubble(const FMHost *h, const char *t) { snprintf(said, sizeof said, "%s", t); }
static int command(const FMHost *h, const char *n, const char *i, FMTrackCallback r, void *ctx) { run = r, runCtx = ctx; return 1; }
static int menu(const FMHost *h, const char *t, const char *c, FMTrackPredicate p, void *ctx) { return 1; }
static int on(const FMHost *h, FMEvent e, FMEventCallback cb, void *ctx) { return 1; }
static void dirty(void) { volatile char junk[4096]; memset((char *)junk, 'X', sizeof junk); }
int main(void) {
    FMHost h = {0};
    h.size = sizeof h, h.setting_string = tooLong, h.bubble = bubble, h.command = command, h.menu_item = menu, h.on = on;
    if (fm_mod_main(&h) || !run) return 2;
    dirty();
    run(runCtx, 0);
    printf("%s\n", said);
    return strcmp(said, "Hello") != 0;
}
C
clang -Wall -I sdk/include -o "$tmp/greet" "$tmp/greet.c" sdk/template/template.c 2> "$tmp/greet.log" && "$tmp/greet" >> "$tmp/greet.log"
ok $? "the template falls back when the greeting doesn't fit its buffer" "$(tail -c 80 "$tmp/greet.log")"

printf '#include "fruitymods.h"\nint f(const FMHost *h) { return FM_HAS(h, hook_anchor); }\n' > "$tmp/cxx.cpp"
clang++ -fsyntax-only -Wall -Werror -I sdk/include "$tmp/cxx.cpp" 2> "$tmp/cxx.log"
ok $? "the header compiles as C++" "$(head -3 "$tmp/cxx.log")"

# FMHost's current layout: one line per field, "offset name". Fields are read from the struct's text.
fields=$(perl -0pe 's,/\*.*?\*/,,gs' sdk/include/fruitymods.h | awk '/^struct FMHost \{/{on=1; next} on && /^\};/{exit} on' |
  grep -oE '\(\*[a-z_0-9]+\)|[a-z_0-9]+(, *\**[a-z_0-9]+)* *;' | tr -d '(*);' | tr ',' '\n' | tr -d ' ')
{ echo '#include <stdio.h>'; echo '#include "fruitymods.h"'; echo 'int main(void) {'
  for f in $fields; do echo "printf(\"%zu $f\\n\", offsetof(FMHost, $f));"; done; echo 'return 0; }'; } > "$tmp/layout.c"
clang -Wall -Werror -I sdk/include -o "$tmp/layout" "$tmp/layout.c" 2> "$tmp/layout.log" && "$tmp/layout" > "$tmp/layout.txt"
ok $? "FMHost's layout is readable" "$(head -3 "$tmp/layout.log")"
# --record-layout: after a field was appended on purpose, record the new layout (the check then holds it).
[ "$1" = --record-layout ] && cp "$tmp/layout.txt" tests/sdk_layout.txt
n=$(wc -l < tests/sdk_layout.txt | tr -d ' ')
[ "$n" -gt 0 ] || n=1000000
head -n "$n" "$tmp/layout.txt" | diff -q - tests/sdk_layout.txt > /dev/null
ok $? "FMHost only grew at its end ($n recorded fields, $(wc -l < "$tmp/layout.txt") now)" \
  "$(head -n "$n" "$tmp/layout.txt" | diff - tests/sdk_layout.txt | head -4 | tr '\n' ' ')"

${PYTHON:-python3} - > "$tmp/cases.log" 2>&1 <<'PY'
import hashlib, json, sys
cases = json.load(open("tests/shared_cases.json"))
assert {"rules", "platform", "gate", "backup_names"} <= cases.keys()
for c in cases["gate"]:
    assert {"name", "folder", "manifest", "disabled", "loaded", "refusal"} <= c.keys(), c.get("name")
for c in cases["backup_names"]:
    path = c["path"]
    stem = path.rsplit("/", 1)[1].rsplit(".", 1)[0]
    want = f"{stem} {hashlib.sha256(path.encode()).hexdigest()[:8]}"
    assert c["folder"] == want, f"{path}: {c['folder']} != {want}"
print(len(cases["gate"]), "gate cases,", len(cases["backup_names"]), "backup names")
PY
ok $? "shared cases: $(tail -1 "$tmp/cases.log")"

echo "sdk: $pass passed, $fail failed"
[ "$fail" = 0 ]
