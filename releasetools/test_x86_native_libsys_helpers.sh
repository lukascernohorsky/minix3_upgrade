#!/bin/sh
# Compile the actual portable utility objects selected by production libsys.
# This is not a full libsys archive and does not implement or call IPC.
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
cat > "$work/client.c" <<'CLIENT'
#include <minix/utility_helpers.h>
#include <minix/optset.h>
#include <minix/clock_helpers.h>
uint32_t ordinary_helpers(struct optset *, char *, long *);
uint32_t ordinary_helpers(struct optset *table, char *settings, long *number)
{
    optset_parse(table, settings);
    return sqrt_approx(81) + (uint32_t)delta_frclock_64(2, 5) +
        (uint32_t)env_parse("example", "d", 0, number, 0, 100);
}
CLIENT
for bits in 32 64; do
    case "$bits" in
      32) machine=i386; arch=i386; machdesc='Intel 80386'; emulation=elf_i386;;
      64) machine=amd64; arch=x86_64; machdesc='Advanced Micro Devices X86-64'; emulation=elf_x86_64;;
    esac
    x86_archive_model
    inc="$headers/ELF$bits"
    test -f "$inc/minix/utility_helpers.h"
    cmp "$root/minix/include/minix/utility_helpers.h" "$inc/minix/utility_helpers.h"
    if [ "$native_archive" = yes ]; then active_cc=clang; else active_cc=gcc; model_cc="$model_cc $model_flags"; fi
    obj="$work/obj$bits"; mkdir "$obj"
    libsys_make()
    {
        MAKEOBJDIR="$obj" MAKESYSPATH="$root/share/mk" \
            CPPFLAGS="-nostdinc -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE -D_MINIX_SYSTEM -D_SYSTEM -I$inc -isystem $builtin" \
            CFLAGS="-ffreestanding -fno-builtin -fno-stack-protector -fno-pie -fno-pic -std=gnu99 -Wall -Werror -O2" \
            "$nbmake" -m "$root/share/mk" -C "$root/minix/lib/libsys" \
            MACHINE="$machine" MACHINE_ARCH="$arch" NETBSDSRCDIR="$root" \
            _SRC_TOP_OBJ_="$obj" USETOOLS=no MKUNPRIVED=yes CC="$model_cc" \
            ACTIVE_CC="$active_cc" MKPIC=no MKPROFILE=no MKDEBUG=no "$@"
    }
    libsys_make -V '${OBJS}' > "$work/raw"
    awk '{for(i=1;i<=NF;i++) print $i}' "$work/raw" > "$work/manifest"
    sort "$work/manifest" > "$work/sorted"
    sort -u "$work/manifest" > "$work/unique"
    cmp "$work/sorted" "$work/unique"
    for name in clock_core optset sqrt_approx env_parse; do
        test "$(grep -Fxc "$name.o" "$work/manifest")" -eq 1
    done
    if ! libsys_make clock_core.o optset.o sqrt_approx.o env_parse.o > "$work/compile.log" 2>&1; then
        cat "$work/compile.log"; exit 1
    fi
    x86_archive_check_compiles "$work/compile.log" 4
    for name in clock_core optset sqrt_approx env_parse; do
        "${READELF:-readelf}" -h "$obj/$name.o" > "$work/elf"
        grep -Eq "Class:[[:space:]]+ELF$bits" "$work/elf"
        grep -Eq "Machine:[[:space:]]+$machdesc" "$work/elf"
        grep -Eq "Type:[[:space:]]+REL" "$work/elf"
    done
    x86_archive_compile -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE -D_MINIX_SYSTEM -D_SYSTEM \
        -nostdinc "-I$inc" -isystem "$builtin" -std=gnu99 -Wall -Wextra -Werror \
        -ffreestanding -fno-builtin -c "$work/client.c" -o "$work/client.$bits.o"
    "$target_ld" -m "$emulation" -r "$work/client.$bits.o" \
        "$obj/clock_core.o" "$obj/optset.o" "$obj/sqrt_approx.o" "$obj/env_parse.o" \
        -o "$work/linked.$bits.o"
    "${NM:-nm}" -g -P "$work/linked.$bits.o" > "$work/symbols"
    for sym in ordinary_helpers optset_parse sqrt_approx env_parse delta_frclock_64; do
        awk -v sym="$sym" '$1==sym && $2=="T"{ok=1} END{exit !ok}' "$work/symbols"
    done
    for sym in env_get_param env_panic read_tsc_64; do
        awk -v sym="$sym" '$1==sym && $2=="U"{ok=1} END{exit !ok}' "$work/symbols"
    done
    echo "PASS: $label ELF$bits four production libsys helper objects and staged-header link (service imports retained)"
done
# Only the pure arithmetic function is exercised with a host-compatible
# object; no target or provider-dependent code is executed.
if [ "$native_archive" = no ]; then
    cat > "$work/math-host.c" <<'CLIENT'
#include <stdint.h>
extern uint32_t sqrt_approx(uint32_t);
int main(void)
{
    for (uint32_t n=1; n<=65535; n++) {
        uint32_t sq=n*n;
        if (sqrt_approx(sq)!=n || sqrt_approx(sq-1)!=n-1) return 1;
    }
    return sqrt_approx(0)!=0 || sqrt_approx(UINT32_MAX)!=65535;
}
CLIENT
    "${CC:-cc}" -O2 -no-pie "$work/math-host.c" "$work/obj64/sqrt_approx.o" -o "$work/math-host"
    "$work/math-host"
    echo "PASS: host-ABI ELF64 pure production integer square root at all 65535 square boundaries"
fi
