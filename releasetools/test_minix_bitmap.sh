#!/bin/sh
# Use the installed MINIX headers, without relying on drivers.h include order.
set -eu
cc=$1
sysroot=$2
for mode in up smp; do
    set -- -D_MINIX_SYSTEM -D_SYSTEM
    if [ "$mode" = smp ]; then
        set -- "$@" -DCONFIG_SMP -DCONFIG_MAX_CPUS=8
    fi
    "$cc" --sysroot="$sysroot" -std=gnu99 -Wall -Werror "$@" -x c -fsyntax-only - <<'C'
#define _NETBSD_SOURCE 1
#define _POSIX_SOURCE 1
#include <minix/bitmap.h>
#include <minix/bitmap.h>
typedef char chunks_check[BITMAP_CHUNKS(BITCHUNK_BITS + 1) == 2 ? 1 : -1];
void bitmap_probe(bitchunk_t *map)
{
#ifdef CONFIG_SMP
    bits_fill(map, BITCHUNK_BITS + 1);
#else
    bit_fill(map[0]);
#endif
}
C
    # C declarations must not reach an assembler translation unit.
    "$cc" --sysroot="$sysroot" "$@" -x assembler-with-cpp -c -o /dev/null - <<'ASM'
#include <minix/bitmap.h>
ASM
done
