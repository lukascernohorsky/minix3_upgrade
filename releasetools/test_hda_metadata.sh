#!/bin/sh
# CPU-only fixture and production-header object compile, no device access.
set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
core=minix/drivers/audio/hdaudio_metadata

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
case "${HDA_UBSAN:-0}" in
    0) set -- ;;
    1) set -- -fsanitize=undefined -fno-sanitize-recover=all ;;
    *) echo "HDA_UBSAN must be 0 or 1" >&2; exit 2 ;;
esac
# A native 64-bit host run of the same ordinary fixture is not a MINIX
# target runtime claim. The object checks below are independently performed.
"${CC:-cc}" -m64 -std=c99 -O2 -Wall -Wextra -Werror -pedantic "$@" \
    -I"$core" "$core/hda_metadata.c" releasetools/test_hda_metadata.c \
    -o "$work/test"
LC_ALL=C "${READELF:-readelf}" -h "$work/test" | grep -Eq 'Class:[[:space:]]+ELF64'
"$work/test"

cat > "$work/types.c" <<'C_TYPES'
#include <stddef.h>
#include "hda_metadata.h"

_Static_assert(sizeof(void *) * 8 == EXPECT_BITS, "pointer data model");
_Static_assert(sizeof(size_t) * 8 == EXPECT_BITS, "size_t data model");
_Static_assert(sizeof(((struct hda_codec_metadata *)0)->vendor_id) == 2,
    "vendor ID width");
_Static_assert(sizeof(((struct hda_codec_metadata *)0)->spec_major) == 1,
    "specification version width");
_Static_assert(sizeof(((struct hda_group_metadata *)0)->raw_type) == 1,
    "function group type width");
_Static_assert(sizeof(((struct hda_widget_metadata *)0)->advertised_channels) == 1,
    "channel count width");
_Static_assert(sizeof(((struct hda_widget_metadata *)0)->features) == 2,
    "widget feature width");
_Static_assert(sizeof(((struct hda_format_metadata *)0)->rates[0]) == 4,
    "sample frequency width");
_Static_assert(sizeof(((struct hda_format_metadata *)0)->widths[0]) == 1,
    "sample bit-depth width");
_Static_assert(sizeof(((struct hda_format_metadata *)0)->stream_formats) == 1,
    "stream-format flag width");
_Static_assert(sizeof(((struct hda_pin_metadata *)0)->features) == 4,
    "pin capability feature width");
_Static_assert(sizeof(((struct hda_pin_metadata *)0)->raw_vref_capabilities) == 1,
    "raw VRef bitmap width");
_Static_assert(sizeof(((struct hda_format_observation *)0)->pcm_word) == 4, "PCM observation width");
_Static_assert(sizeof(((struct hda_format_observation *)0)->stream_word) == 4, "stream observation width");
_Static_assert(sizeof(((struct hda_amp_metadata *)0)->zero_db_offset) == 1, "amp offset width");
_Static_assert(sizeof(((struct hda_amp_metadata *)0)->level_count) == 1, "amp count width");
_Static_assert(sizeof(((struct hda_amp_metadata *)0)->step_quarter_db) == 1, "amp step width");
_Static_assert(sizeof(((struct hda_amp_gain_bounds *)0)->min_quarter_db) == 2, "amp lower gain width");
_Static_assert(sizeof(((struct hda_amp_gain_bounds *)0)->max_quarter_db) == 2, "amp upper gain width");
_Static_assert(sizeof(((struct hda_amp_observation *)0)->word) == 4, "amp observation width");
_Static_assert(sizeof(((struct hda_pin_configuration *)0)->location) == 1, "configuration location width");
_Static_assert(sizeof(((struct hda_pin_configuration *)0)->default_device) == 1, "configuration device width");
_Static_assert(sizeof(((struct hda_pin_configuration *)0)->association) == 1, "configuration association width");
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
        for source in "$core/hda_metadata.c" "$work/types.c" releasetools/hda-metadata-report/report.c; do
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
        echo "Production-header HDA metadata and offline CLI $sysarch $mode ELF$bits objects and field widths passed"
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
