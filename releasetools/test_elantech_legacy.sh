#!/bin/sh
# CPU-only fixture and production-header i386 object compile, no device access.
set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
core=minix/drivers/hid/pckbd
"${CC:-cc}" -std=c99 -O2 -Wall -Wextra -Werror -pedantic \
    -I"$core" "$core/elantech_legacy.c" releasetools/test_elantech_legacy.c \
    -o "$work/test"
"$work/test"
mkdir "$work/machine"
for dir in sys/arch/i386/include minix/include/arch/i386/include; do
    for header in "$PWD/$dir/"*; do
        ln -sf "$header" "$work/machine/${header##*/}"
    done
done
ln -s "$PWD/sys/arch/i386/include" "$work/i386"
ln -s "$PWD/sys/arch/x86/include" "$work/x86"
ln -s "$PWD/sys/sys/stdint.h" "$work/stdint.h"
for mode in up smp; do
    set --
    [ "$mode" != smp ] || set -- -DCONFIG_SMP -DCONFIG_MAX_CPUS=8
    "${CC:-cc}" -m32 -O2 -std=gnu99 -ffreestanding -fno-builtin \
        -D__minix -D__NetBSD__ -D_MINIX -D_MINIX_SYSTEM=1 "$@" \
        -I"$work" -Iminix/include -Iinclude -Isys \
        -Wall -Wextra -Werror -Wmissing-prototypes -Wstrict-prototypes \
        -Wshadow -Wcast-qual -c "$core/elantech_legacy.c" -o "$work/$mode.o"
    LC_ALL=C "${READELF:-readelf}" -h "$work/$mode.o" | grep -Eq 'Class:[[:space:]]+ELF32'
    LC_ALL=C "${READELF:-readelf}" -h "$work/$mode.o" | grep -Eq 'Machine:[[:space:]]+Intel 80386'
    echo "Production-header Elantech legacy i386 $mode ELF32 object passed"
done
