#!/bin/sh
# Actual clock_time.c, with a harmless local kernel-info fixture, preserves
# old i386 rounding and handles full native uint32_t clock-rate range.
set -eu
[ "$#" -eq 1 ] || { echo "usage: $0 STAGED_HEADERS" >&2; exit 2; }
headers=$(cd "$1" && pwd -P)
cd "$(dirname "$0")/.."; root=$PWD
. "$root/releasetools/x86-native-archive-tools.sh"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
export LC_ALL=C
x86_archive_mode
if [ "$native_archive" = yes ]; then label='actual MINIX Clang'; else label='host-model GCC'; fi
x86_archive_check_input "$headers"
cat > "$work/client.c" <<'C'
#include <minix/type.h>
#include <minix/sysutil.h>
#include <sys/time.h>
#include <stdint.h>
#include <limits.h>

static struct kclockinfo clockinfo;
static struct minix_kerninfo kerninfo;
struct minix_kerninfo *get_minix_kerninfo(void) { return &kerninfo; }

static int test(uint32_t rate,uint32_t ticks,long expected)
{
    struct timespec tv;
    clockinfo.boottime=123;
    clockinfo.realtime=ticks;
    clockinfo.hz=rate;
    if (clock_time(&tv)!=(time_t)(123+ticks/rate) ||
        tv.tv_sec!=(time_t)(123+ticks/rate) || tv.tv_nsec!=expected) return 1;
    return clock_time(NULL)!=(time_t)(123+ticks/rate);
}

int main(void)
{
    kerninfo.kclockinfo=&clockinfo;
    if (test(100,199,990000000L) || test(50,50,0)) return 1;
#if defined(__LP64__)
    if (test(UINT32_MAX,UINT32_MAX-1,999975000L) ||
        test(UINT32_C(4000000000),UINT32_C(2000000000),500000000L) ||
        test(UINT32_MAX,0,0)) return 2;
#else
    /* Legacy documented fallback for rates above the signed 32-bit bound. */
    if (test(UINT32_MAX,UINT32_MAX-1,0)) return 2;
#endif
    return 0;
}
C
for bits in 32 64; do
    x86_archive_model
    inc="$headers/ELF$bits"
    x86_archive_compile -D__NetBSD__ -D_MINIX -D_MINIX_SYSTEM=1 \
        -nostdinc -I"$inc" -isystem "$builtin" -ffreestanding -fno-builtin \
        -std=gnu99 -Wformat -Werror -Iminix -Ilib/libc/include -c minix/lib/libsys/clock_time.c \
        -o "$work/clock$bits.o"
    x86_archive_compile -D__NetBSD__ -D_MINIX -D_MINIX_SYSTEM=1 \
        -nostdinc -I"$inc" -isystem "$builtin" -ffreestanding -fno-builtin \
        -std=gnu99 -Wall -Wextra -Werror -Iminix -Ilib/libc/include -c "$work/client.c" \
        -o "$work/client$bits.o"
    echo "PASS: $label ELF$bits actual clock_time and full-width rate fixture; no target execution"
done
if [ "$native_archive" = no ]; then
    "${CC:-cc}" -m64 "$work/clock64.o" "$work/client64.o" -o "$work/client"
    "$work/client"
    echo 'PASS: host-ABI ELF64 actual clock_time normal rounding and maximum native rate'
fi
