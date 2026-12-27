#!/bin/sh
# CPU-only fixture and production-header object compile, no device access.
set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
core=minix/drivers/video/gma945_metadata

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
case "${GMA945_UBSAN:-0}" in
    0) set -- ;;
    1) set -- -fsanitize=undefined -fno-sanitize-recover=all ;;
    *) echo "GMA945_UBSAN must be 0 or 1" >&2; exit 2 ;;
esac
# A native 64-bit host run of the same ordinary fixture is not a MINIX
# target runtime claim. The object checks below are independently performed.
"${CC:-cc}" -m64 -std=c99 -O2 -Wall -Wextra -Werror -pedantic "$@" \
    -I"$core" "$core/gma945_metadata.c" releasetools/test_gma945_metadata.c \
    -o "$work/test"
LC_ALL=C "${READELF:-readelf}" -h "$work/test" | grep -Eq 'Class:[[:space:]]+ELF64'
"$work/test"
"${CC:-cc}" -m64 -std=c99 -O2 -Wall -Wextra -Werror -pedantic "$@" \
    -I"$core" "$core/gma945_metadata.c" releasetools/gma945-report/report.c \
    -o "$work/report"
sh releasetools/test_report_success_status.sh releasetools/gma945-report/check.sh "$work/report"

cat > "$work/types.c" <<'C_TYPES'
#include <stddef.h>
#include "gma945_metadata.h"

_Static_assert(sizeof(void *) * 8 == EXPECT_BITS, "pointer data model");
_Static_assert(sizeof(size_t) * 8 == EXPECT_BITS, "size_t data model");
_Static_assert(sizeof(((struct gma945_metadata *)0)->vendor_id) == 2,
    "PCI vendor ID width");
_Static_assert(sizeof(((struct gma945_metadata *)0)->product_id) == 2,
    "PCI product ID width");
_Static_assert(sizeof(((struct gma945_metadata *)0)->base_class) == 1,
    "PCI base-class width");
_Static_assert(sizeof(((struct gma945_metadata *)0)->reference_generation) == 1,
    "reference generation width");
_Static_assert(sizeof(((struct gma945_linear_geometry *)0)->storage_bytes) == 8,
    "linear storage byte count width");
_Static_assert(sizeof(((struct gma945_linear_geometry *)0)->visible_bytes) == 8,
    "visible pixel byte count width");
_Static_assert(sizeof(((struct gma945_linear_region *)0)->first_byte) == 8 &&
    sizeof(((struct gma945_linear_region *)0)->end_byte) == 8 &&
    sizeof(((struct gma945_linear_region *)0)->row_bytes) == 8 &&
    sizeof(((struct gma945_linear_region *)0)->pixel_bytes) == 8,
    "rectangular region geometry widths");
_Static_assert(sizeof(((struct gma945_pixel_layout *)0)->red_mask) == 4,
    "pixel mask width");
_Static_assert(sizeof(((struct gma945_pixel_layout *)0)->red_shift) == 1,
    "pixel shift width");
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
        for source in "$core/gma945_metadata.c" "$work/types.c" releasetools/gma945-report/report.c; do
            object="$work/$bits-$mode-${source##*/}.o"
            "${CC:-cc}" -m"$bits" -O2 -std=gnu99 -ffreestanding -fno-builtin \
                -D__minix -D__NetBSD__ -D_MINIX -D_MINIX_SYSTEM=1 \
                -DEXPECT_BITS="$bits" "$@" \
                -I"$core" -I"$inc" -I"$tree/minix/include" -I"$tree/include" -I"$tree/sys" \
                -Wall -Wextra -Werror -Wmissing-prototypes -Wstrict-prototypes \
                -Wshadow -Wcast-qual -c "$source" -o "$object"
            LC_ALL=C "${READELF:-readelf}" -h "$object" | grep -Eq "Class:[[:space:]]+ELF$bits"
            LC_ALL=C "${READELF:-readelf}" -h "$object" | grep -Eq "Machine:[[:space:]]+$machine"
        done
        case "$bits" in 32) ldmodel=elf_i386;; 64) ldmodel=elf_x86_64;; esac
        "${LD:-ld}" -m "$ldmodel" -r "$work/$bits-$mode-gma945_metadata.c.o" \
            "$work/$bits-$mode-report.c.o" -o "$work/$bits-$mode-report-linked.o"
        LC_ALL=C "${READELF:-readelf}" -h "$work/$bits-$mode-report-linked.o" |
            grep -Eq "Class:[[:space:]]+ELF$bits"
        "${NM:-nm}" -u "$work/$bits-$mode-report-linked.o" > "$work/imports"
        if grep -Eq 'gma945_' "$work/imports"; then
            echo 'Unresolved GMA945 metadata report helper' >&2
            exit 1
        fi
        echo "Production-header Intel 945 identity metadata $sysarch $mode ELF$bits object, field widths and report link passed"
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
