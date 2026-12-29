#!/bin/sh
# Host model of the actual imported wc stream algorithm. The native
# target has different libc/BUFSIZ; no guest executable is run here.
set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
cat > "$work/host-cdefs.h" <<'C'
#include <sys/cdefs.h>
#ifndef __dead
#define __dead __attribute__((noreturn))
#endif
C
"${CC:-cc}" -std=gnu99 -Wall -Wextra -Werror -Dlint -D__minix \
    -include "$work/host-cdefs.h" usr.bin/wc/wc.c -o "$work/wc"
cat > "$work/bufsize.c" <<'C'
#include <stdio.h>
int main(void) { printf("%d\n", BUFSIZ); return 0; }
C
"${CC:-cc}" -std=c17 -Wall -Wextra -Werror "$work/bufsize.c" -o "$work/bufsize"
chunk=$("$work/bufsize")
LC_ALL=C awk 'BEGIN {for(i=0;i<20000;i++) printf "a"; printf " b\nc d\n"}' > "$work/ascii"
result=$(LC_ALL=C "$work/wc" -lwc < "$work/ascii")
set -- $result
test "$#" -eq 3 && test "$1" -eq 2 && test "$2" -eq 4 && test "$3" -eq 20007
# Cross the host's actual read boundary with one two-byte UTF-8 character.
# A usable UTF-8 locale is mandatory for this particular check.
utf8=
for name in C.UTF-8 C.utf8 en_US.UTF-8; do
    if charmap=$(LC_ALL="$name" locale charmap 2>/dev/null); then
        case "$charmap" in UTF-8|UTF8) utf8=$name; break;; esac
    fi
done
test -n "$utf8" || { echo "wc stream fixture requires a UTF-8 locale" >&2; exit 1; }
LC_ALL=C awk -v n="$((chunk-1))" 'BEGIN {for(i=0;i<n;i++) printf "a"}' > "$work/utf8"
printf '\303\251 b\n' >> "$work/utf8"
result=$(LC_ALL="$utf8" "$work/wc" -lwm < "$work/utf8")
set -- $result
test "$#" -eq 3 && test "$1" -eq 1 && test "$2" -eq 2 && test "$3" -eq "$((chunk+3))"
result=$(LC_ALL="$utf8" "$work/wc" -c < "$work/utf8")
set -- $result
test "$#" -eq 1 && test "$1" -eq "$((chunk+4))"
echo "PASS: actual wc host stream, ASCII counts and UTF-8 split at read boundary"
