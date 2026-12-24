#!/bin/sh
# SPDX-License-Identifier: BSD-2-Clause
set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
core=releasetools/trace-format
amd64_tree=
case "$#" in
  0) ;;
  2) [ "$1" = --amd64-tree ] || exit 2; amd64_tree=$(CDPATH= cd -- "$2" && pwd);;
  *) exit 2;;
esac
case "${TRACE_FORMAT_UBSAN:-0}" in
  0) set --;;
  1) set -- -fsanitize=undefined -fno-sanitize-recover=all;;
  *) exit 2;;
esac
"${CC:-cc}" -std=c99 -O2 -Wall -Wextra -Werror -pedantic "$@" -I"$core" \
    "$core/trace_format.c" releasetools/test_trace_format.c -o "$work/test"
"$work/test"
cat > "$work/types.c" <<'C_TYPES'
#include "trace_format.h"
_Static_assert(TRACE_WIRE_SIZE==8,"wire size");
_Static_assert(sizeof(((struct trace_event *)0)->category)==1,"category width");
_Static_assert(sizeof(((struct trace_event *)0)->duration_us)==4,"duration width");
_Static_assert(sizeof(((struct trace_bucket *)0)->total_us)==8,"sum width");
C_TYPES
compile_target()
(
    tree=$1; bits=$2; arch=$3; minixarch=$4
    inc="$work/include$bits"
    mkdir -p "$inc/machine"
    for dir in "$tree/sys/arch/$arch/include" "$tree/minix/include/arch/$minixarch/include"; do
        test -d "$dir"
        for header in "$dir/"*; do ln -sf "$header" "$inc/machine/${header##*/}"; done
    done
    ln -s "$tree/sys/arch/x86/include" "$inc/x86"
    ln -s "$tree/sys/sys/stdint.h" "$inc/stdint.h"
    if [ "$bits" = 32 ]; then ln -s "$tree/sys/arch/i386/include" "$inc/i386"; fi
    builtin=$("${CC:-cc}" -m"$bits" -print-file-name=include)
    for source in "$core/trace_format.c" "$work/types.c"; do
        object="$work/$bits-${source##*/}.o"
        "${CC:-cc}" -m"$bits" -O2 -std=gnu99 -ffreestanding -fno-builtin -nostdinc \
            -D__minix -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE \
            -I"$core" -I"$inc" -I"$tree/minix/include" -I"$tree/include" -I"$tree/sys" \
            -isystem "$builtin" -Wall -Wextra -Werror -c "$source" -o "$object"
        LC_ALL=C "${READELF:-readelf}" -h "$object" | grep -Eq "Class:[[:space:]]+ELF$bits"
    done
    echo "PASS: actual ELF$bits target diagnostic format objects and field widths"
)
compile_target "$PWD" 32 i386 i386
if [ -n "$amd64_tree" ]; then
    compile_target "$amd64_tree" 64 amd64 x86_64
fi
