#!/bin/sh
# Ordinary byte conversion and display-prefix tests; no devices or guest.
set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
awk '/^dd_swab_inplace\(/ { print "static void"; active=1; found++ }
    active {print}
    active && /^}/ {active=0}
    END {if(found!=1 || active) exit 1}' bin/dd/dd.c > "$work/swab.inc"
awk '/^stat_vis_prefix\(/ { print "static size_t"; active=1; found++ }
    active {print}
    active && /^}/ {active=0}
    END {if(found!=1 || active) exit 1}' usr.bin/stat/stat.c > "$work/prefix.inc"
cat > "$work/check.c" <<'C'
#include <assert.h>
#include <stddef.h>
#include <string.h>
#include "swab.inc"
#include "prefix.inc"
int main(void)
{
    size_t i,n;
    unsigned char b[65], original[65];
    char dst[8];
    for (n=0; n<=64; n++) {
        for (i=0;i<sizeof b;i++) original[i]=b[i]=(unsigned char)i;
        dd_swab_inplace(b,n);
        for (i=0;i<sizeof b;i++) {
            size_t want=i;
            if (i<n-(n%2)) want=i^1U;
            assert(b[i]==original[want]);
        }
    }
    memset(dst,'x',sizeof dst);
    assert(stat_vis_prefix(dst," -> file",4)==4 && memcmp(dst," -> ",4)==0 && dst[4]=='x');
    memset(dst,'x',sizeof dst);
    assert(stat_vis_prefix(dst,"",4)==0 && dst[0]=='x');
    assert(stat_vis_prefix(dst,"a",4)==1 && dst[0]=='a' && dst[1]=='x');
    assert(stat_vis_prefix(dst,"plain",0)==0 && dst[0]=='a');
    return 0;
}
C
for mode in normal ubsan; do
    flags=
    [ "$mode" != ubsan ] || flags='-fsanitize=undefined -fno-sanitize-recover=all'
    "${CC:-cc}" -std=c99 -O2 -Wall -Wextra -Werror $flags "$work/check.c" -o "$work/check"
    "$work/check"
done
echo 'PASS: actual dd in-place byte-pair conversion and stat exact displayed prefix (ordinary buffers)'
