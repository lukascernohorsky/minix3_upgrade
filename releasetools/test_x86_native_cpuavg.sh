#!/bin/sh
# Real production accounting object shared by the kernel and MIB.
# Native lanes compile/link only, no target execution.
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
#include <minix/cpuavg_helpers.h>
uint32_t accounting_client(struct cpuavg *ca, clock_t now, clock_t hz,
    uint32_t *ticks, uint32_t *estimate)
{
    cpuavg_init(ca);
    cpuavg_increment(ca, now, hz);
    return cpuavg_getstats(ca, ticks, estimate, now, hz) + cpuavg_getccpu();
}
C
for bits in 32 64; do
    case "$bits" in
      32) machine=i386; arch=i386; machdesc='Intel 80386'; emulation=elf_i386;;
      64) machine=amd64; arch=x86_64; machdesc='Advanced Micro Devices X86-64'; emulation=elf_x86_64;;
    esac
    x86_archive_model
    inc="$headers/ELF$bits"
    cmp "$root/minix/include/minix/cpuavg_helpers.h" "$inc/minix/cpuavg_helpers.h"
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
    test "$(grep -Fxc cpuavg.o "$work/manifest")" = 1
    if ! libsys_make cpuavg.o > "$work/compile.log" 2>&1; then cat "$work/compile.log"; exit 1; fi
    x86_archive_check_compiles "$work/compile.log" 1
    "${READELF:-readelf}" -h "$obj/cpuavg.o" > "$work/elf"
    grep -Eq "Class:[[:space:]]+ELF$bits" "$work/elf"
    grep -Eq "Machine:[[:space:]]+$machdesc" "$work/elf"
    grep -Eq "Type:[[:space:]]+REL" "$work/elf"
    x86_archive_compile -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE -D_MINIX_SYSTEM -D_SYSTEM \
        -nostdinc "-I$inc" -isystem "$builtin" -std=gnu99 -Wall -Wextra -Werror \
        -ffreestanding -fno-builtin -O2 -c "$work/client.c" -o "$work/client.o"
    "${NM:-nm}" -g -P "$work/client.o" > "$work/without"
    "$target_ld" -m "$emulation" -r "$work/client.o" "$obj/cpuavg.o" -o "$work/linked.o"
    "${NM:-nm}" -g -P "$work/linked.o" > "$work/with"
    for sym in cpuavg_init cpuavg_increment cpuavg_getstats cpuavg_getccpu; do
        awk -v sym="$sym" '$1==sym && $2=="U"{ok=1} END{exit !ok}' "$work/without"
        awk -v sym="$sym" '$1==sym && $2=="T"{ok=1} $1==sym && $2=="U"{bad=1} END{exit bad || !ok}' "$work/with"
    done
    echo "PASS: $label ELF$bits actual production kernel/MIB cpuavg object and staged typed client (four resolved imports; no target execution)"
done
if [ "$native_archive" = no ]; then
    # Pure arithmetic only, using the host-compatible ELF64 production
    # object and staged declarations; this is not MINIX runtime execution.
    cat > "$work/host.c" <<'C'
#include <minix/cpuavg_helpers.h>
#include <sys/param.h>
int main(void)
{
    struct cpuavg ca, saved;
    uint32_t ticks, estimate, avg;
    clock_t now;
    cpuavg_init(&ca);
    if (ca.ca_base || ca.ca_run || ca.ca_last || ca.ca_avg ||
        cpuavg_getccpu() != 1948 || FSCALE != 2048) return 1;
    for (now = 1; now <= 60; now++) cpuavg_increment(&ca, now, 60);
    saved = ca;
    avg = cpuavg_getstats(&ca, &ticks, &estimate, 61, 60);
    if (avg != 100 || ticks != 0 || estimate != 100 ||
        ca.ca_base != saved.ca_base || ca.ca_run != saved.ca_run ||
        ca.ca_last != saved.ca_last || ca.ca_avg != saved.ca_avg) return 2;
    avg = cpuavg_getstats(&ca, &ticks, &estimate, 121, 60);
    if (avg != 95 || ticks != 0 || estimate != 0) return 3;
    avg = cpuavg_getstats(&ca, &ticks, &estimate, 20000, 60);
    if (avg || ticks || estimate) return 4;
    cpuavg_increment(&ca, 61, 60);
    avg = cpuavg_getstats(&ca, &ticks, &estimate, 61, 60);
    return avg != 100 || ticks != 1 || estimate != 100;
}
C
    "${CC:-cc}" -m64 -D__minix -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE -nostdinc \
        -I"$headers/ELF64" -isystem "$builtin" -std=gnu99 -Wall -Wextra -Werror \
        -ffreestanding -fno-builtin -fno-pie -O2 -c "$work/host.c" -o "$work/host.o"
    "${CC:-cc}" -no-pie "$work/host.o" "$work/obj64/cpuavg.o" -o "$work/host"
    "$work/host"
    echo "PASS: host-ABI ELF64 production CPU usage initialization, read-only snapshot, full utilization and idle decay"
fi
