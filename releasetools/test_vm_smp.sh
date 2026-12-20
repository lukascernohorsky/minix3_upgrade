#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cat > "$tmp/test.c" <<'C'
#include <sys/types.h>
#include <sys/mman.h>
#include <sys/wait.h>
#include <unistd.h>
#include <errno.h>
#include <stdio.h>
#define PAGE_SIZE ((size_t)sysconf(_SC_PAGESIZE))
C
sed -n '/^smp_stress(void)$/,/^}/p' minix/tests/test74.c > "$tmp/body"
echo 'static int' >> "$tmp/test.c"
cat "$tmp/body" >> "$tmp/test.c"
echo 'int main(void) { return smp_stress(); }' >> "$tmp/test.c"
cc -Wall -Werror -O2 "$tmp/test.c" -o "$tmp/good"
"$tmp/good"
sed 's/_exit(0);/_exit(6);/' "$tmp/test.c" > "$tmp/bad.c"
cc -Wall -Werror -O2 "$tmp/bad.c" -o "$tmp/bad"
if "$tmp/bad" 2>"$tmp/errors"; then exit 1; fi
grep -q 'COW round 0 worker' "$tmp/errors"
echo 'COW stress and child failure detection passed'
