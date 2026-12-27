#!/bin/sh
# CPU-only fixture and production-header object compile, no device access.
set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
core=minix/drivers/hid/pckbd

# The i386 tree does not yet contain native amd64 machine headers. A caller
# may explicitly supply a separate checkout of the amd64 port for its headers.
amd64_tree=
case "$#" in
    0) ;;
    2)
        [ "$1" = --amd64-tree ] || exit 2
        amd64_tree=$(CDPATH= cd -- "$2" && pwd)
        ;;
    *) echo "usage: $0 [--amd64-tree <checkout>]" >&2; exit 2 ;;
esac
case "${ELANTECH_UBSAN:-0}" in
    0) set -- ;;
    1) set -- -fsanitize=undefined -fno-sanitize-recover=all ;;
    *) echo "ELANTECH_UBSAN must be 0 or 1" >&2; exit 2 ;;
esac
# A native 64-bit host run of the same ordinary fixture is not a MINIX
# target runtime claim. The object checks below are independently performed.
"${CC:-cc}" -m64 -std=c99 -O2 -Wall -Wextra -Werror -pedantic "$@" \
    -I"$core" "$core/elantech_legacy.c" releasetools/test_elantech_legacy.c \
    -o "$work/test"
LC_ALL=C "${READELF:-readelf}" -h "$work/test" | grep -Eq 'Class:[[:space:]]+ELF64'
"$work/test"
"${CC:-cc}" -m64 -std=c99 -O2 -Wall -Wextra -Werror -pedantic -Wformat=2 "$@" \
    -I"$core" "$core/elantech_legacy.c" releasetools/elantech-report/report.c \
    -o "$work/report"
sh releasetools/test_report_success_status.sh releasetools/elantech-report/check.sh "$work/report"

cat > "$work/types.c" <<'C_TYPES'
#include "elantech_legacy.h"

_Static_assert(sizeof(void *) * 8 == EXPECT_BITS, "pointer data model");
_Static_assert(sizeof(size_t) * 8 == EXPECT_BITS, "size_t data model");
_Static_assert(sizeof(((struct elantech_legacy_identity *)0)->version) == 4,
    "firmware version width");
_Static_assert(sizeof(((struct elantech_legacy_sample *)0)->x) == 2,
    "coordinate width");
_Static_assert(sizeof(((struct elantech_legacy_sample *)0)->y) == 2,
    "coordinate width");
_Static_assert(sizeof(((struct elantech_legacy_sample *)0)->fingers) == 1,
    "contact count width");
_Static_assert(sizeof(((struct elantech_legacy_sample *)0)->scroll_sample) == 1,
    "scroll sample width");
_Static_assert(sizeof(((struct elantech_legacy_bounds *)0)->x_min) == 2,
    "raw bound width");
_Static_assert(sizeof(((struct elantech_legacy_position *)0)->x) == 2 &&
    sizeof(((struct elantech_legacy_position *)0)->y) == 2,
    "normalized coordinate width");
_Static_assert(sizeof(((struct elantech_legacy_displacement *)0)->dx) == 4 &&
    sizeof(((struct elantech_legacy_displacement *)0)->dy) == 4,
    "signed calibrated difference width");
C_TYPES

compile_target()
(
    tree=$1
    bits=$2
    sysarch=$3
    minixarch=$4
    inc="$work/include$bits"
    mkdir -p "$inc/machine"
    for dir in "$tree/sys/arch/$sysarch/include" "$tree/minix/include/arch/$minixarch/include"; do
        [ -d "$dir" ] || { echo "Missing target headers: $dir" >&2; exit 1; }
        for header in "$dir/"*; do
            ln -sf "$header" "$inc/machine/${header##*/}"
        done
    done
    ln -s "$tree/sys/arch/x86/include" "$inc/x86"
    if [ "$bits" = 32 ]; then
        ln -s "$tree/sys/arch/i386/include" "$inc/i386"
        machine='Intel 80386'
    else
        machine='Advanced Micro Devices X86-64'
    fi
    ln -s "$tree/sys/sys/stdint.h" "$inc/stdint.h"
    for mode in up smp; do
        set --
        [ "$mode" != smp ] || set -- -DCONFIG_SMP -DCONFIG_MAX_CPUS=8
        for source in "$core/elantech_legacy.c" "$work/types.c" releasetools/elantech-report/report.c; do
            object="$work/$bits-$mode-${source##*/}.o"
            "${CC:-cc}" -m"$bits" -O2 -std=gnu99 -ffreestanding -fno-builtin \
                -D__minix -D__NetBSD__ -D_MINIX -D_MINIX_SYSTEM=1 \
                -DEXPECT_BITS="$bits" "$@" \
                -I"$core" -I"$inc" -I"$tree/minix/include" -I"$tree/include" -I"$tree/sys" \
                -Wall -Wextra -Werror -Wmissing-prototypes -Wstrict-prototypes \
                -Wshadow -Wcast-qual -Wformat=2 -c "$source" -o "$object"
            LC_ALL=C "${READELF:-readelf}" -h "$object" | grep -Eq "Class:[[:space:]]+ELF$bits"
            LC_ALL=C "${READELF:-readelf}" -h "$object" | grep -Eq "Machine:[[:space:]]+$machine"
        done
        case "$bits" in 32) ldmodel=elf_i386;; 64) ldmodel=elf_x86_64;; esac
        "${LD:-ld}" -m "$ldmodel" -r "$work/$bits-$mode-elantech_legacy.c.o" \
            "$work/$bits-$mode-report.c.o" -o "$work/$bits-$mode-report-linked.o"
        LC_ALL=C "${READELF:-readelf}" -h "$work/$bits-$mode-report-linked.o" |
            grep -Eq "Class:[[:space:]]+ELF$bits"
        "${NM:-nm}" -u "$work/$bits-$mode-report-linked.o" > "$work/imports"
        if grep -Eq 'elantech_legacy_' "$work/imports"; then
            echo 'Unresolved Elantech metadata report helper' >&2
            exit 1
        fi
        echo "Production-header Elantech legacy $sysarch $mode ELF$bits object, field widths and report link passed"
    done
)
compile_target "$PWD" 32 i386 i386
if [ -n "$amd64_tree" ]; then
    echo "Explicit amd64 header checkout:"
    git -C "$amd64_tree" rev-parse HEAD
    compile_target "$amd64_tree" 64 amd64 x86_64
elif [ -d "$PWD/sys/arch/amd64/include" ] && [ -d "$PWD/minix/include/arch/x86_64/include" ]; then
    compile_target "$PWD" 64 amd64 x86_64
else
    echo 'Native amd64 target headers absent; only the 64-bit host fixture was run.'
    echo 'Use --amd64-tree <checkout> for the explicit native-header object check.'
fi
