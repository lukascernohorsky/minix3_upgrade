#!/bin/sh
# Actual production libsys diagnostics needed by the kernel and services.
# Compile only: never execute stack walking, panic or console output.
set -eu
[ "$#" -eq 2 ] || [ "$#" -eq 3 ] || {
    echo "usage: $0 NBMAKE STAGED_HEADERS [--host-check]" >&2; exit 2
}
nbmake=$(command -v "$1")
case "$nbmake" in /*) ;; *) nbmake="$PWD/$nbmake";; esac
headers=$(cd "$2" && pwd -P)
cd "$(dirname "$0")/.."; root=$PWD
. "$root/releasetools/x86-native-archive-tools.sh"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
export LC_ALL=C
x86_archive_mode
if [ "$#" -eq 3 ]; then
    [ "$3" = --host-check ] && [ "$native_archive" = no ] || exit 2
    label='host-model GCC'
else
    [ "$native_archive" = yes ] || exit 2
    label='actual MINIX Clang + MINIX binutils'
fi
x86_archive_check_input "$headers"
cat > "$work/client.c" <<'C'
#include <minix/diagnostic_helpers.h>
void (*const diagnostic_trace)(void) = util_stacktrace;
void (*const diagnostic_panic)(const char *, ...) = panic;
C
expect_symbol()
{
    "${NM:-nm}" -g -P "$1" > "$work/symbols"
    awk -v sym="$2" -v kind="$3" '$1==sym && $2==kind{ok=1} END{exit !ok}' "$work/symbols"
}
for bits in 32 64; do
    case "$bits" in
      32) machine=i386; arch=i386; machdesc='Intel 80386'; emulation=elf_i386;;
      64) machine=amd64; arch=x86_64; machdesc='Advanced Micro Devices X86-64'; emulation=elf_x86_64;;
    esac
    x86_archive_model
    inc="$headers/ELF$bits"
    cmp "$root/minix/include/minix/diagnostic_helpers.h" "$inc/minix/diagnostic_helpers.h"
    if [ "$native_archive" = yes ]; then active_cc=clang; else active_cc=gcc; model_cc="$model_cc $model_flags"; fi
    obj="$work/obj$bits"; mkdir "$obj"
    libsys_make()
    {
        MAKEOBJDIR="$obj" MAKESYSPATH="$root/share/mk" \
            CPPFLAGS="-nostdinc -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE -I$inc -isystem $builtin" \
            CFLAGS="-ffreestanding -fno-builtin -fno-stack-protector -fno-pie -fno-pic -std=gnu99 -Wall -Werror -O2" \
            "$nbmake" -m "$root/share/mk" -C "$root/minix/lib/libsys" \
            MACHINE="$machine" MACHINE_ARCH="$arch" NETBSDSRCDIR="$root" \
            _SRC_TOP_OBJ_="$obj" USETOOLS=no MKUNPRIVED=yes CC="$model_cc" \
            ACTIVE_CC="$active_cc" MKPIC=no MKPROFILE=no MKDEBUG=no USE_SYSDEBUG=yes "$@"
    }
    libsys_make -V '${OBJS}' > "$work/raw"
    awk '{for(i=1;i<=NF;i++) print $i}' "$work/raw" > "$work/manifest"
    for name in assert stacktrace kputs kprintf; do
        test "$(grep -Fxc "$name.o" "$work/manifest")" = 1
    done
    flags=$(libsys_make -V '${CPPFLAGS}')
    for flag in -D_MINIX_SYSTEM -D_SYSTEM -DUSE_SYSDEBUG; do
        case " $flags " in *" $flag "*) ;; *) exit 1;; esac
    done
    if ! libsys_make assert.o stacktrace.o kputs.o kprintf.o > "$work/compile.log" 2>&1; then
        cat "$work/compile.log"; exit 1
    fi
    x86_archive_check_compiles "$work/compile.log" 4
    for name in assert stacktrace kputs kprintf; do
        "${READELF:-readelf}" -h "$obj/$name.o" > "$work/elf"
        grep -Eq "Class:[[:space:]]+ELF$bits" "$work/elf"
        grep -Eq "Machine:[[:space:]]+$machdesc" "$work/elf"
        grep -Eq "Type:[[:space:]]+REL" "$work/elf"
    done
    expect_symbol "$obj/assert.o" __assert13 T
    expect_symbol "$obj/assert.o" panic U
    expect_symbol "$obj/assert.o" printf U
    expect_symbol "$obj/stacktrace.o" util_stacktrace T
    if [ "$bits" = 32 ]; then
        expect_symbol "$obj/stacktrace.o" get_bp U
    else
        # AMD64 reports its immediate caller only; never require the
        # historical frame-chain dereference on an omitted-frame-pointer ABI.
        "${NM:-nm}" -g -P "$obj/stacktrace.o" > "$work/symbols"
        awk '$1=="get_bp"{bad=1} END{exit bad}' "$work/symbols"
        LC_ALL=C grep -aFq "AMD64 full unwind unavailable" "$obj/stacktrace.o"
    fi
    expect_symbol "$obj/stacktrace.o" printf U
    expect_symbol "$obj/kputs.o" puts T
    expect_symbol "$obj/kputs.o" kputc U
    expect_symbol "$obj/kprintf.o" printf T
    expect_symbol "$obj/kprintf.o" vprintf U
    x86_archive_compile -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE -nostdinc \
        "-I$inc" -isystem "$builtin" -std=gnu99 -Wall -Wextra -Werror \
        -ffreestanding -fno-builtin -c "$work/client.c" -o "$work/client.o"
    expect_symbol "$work/client.o" panic U
    expect_symbol "$work/client.o" util_stacktrace U
    echo "PASS: $label ELF$bits four production libsys diagnostic objects and staged declarations (real providers retained; no execution)"
done
