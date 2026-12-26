#!/bin/sh
# Build the complete ordinary MINIX timer-queue library, not the kernel.
# Only archive/ELF/link metadata is qualified; no target code is executed.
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
#include <minix/timers.h>
int timer_client(void);
static void timer_cb(int arg) { (void)arg; }
int timer_client(void)
{
    minix_timer_t t1, t2, *list = NULL;
    clock_t old_head=0, new_head=0;
    tmr_inittimer(&t1); tmr_inittimer(&t2);
    if (tmrs_settimer(&list, &t1, 10, timer_cb, 1, &old_head, &new_head) || new_head != 10)
        return 1;
    if (!tmrs_settimer(&list, &t2, 20, timer_cb, 2, &old_head, &new_head) || old_head != 10 || new_head != 10)
        return 2;
    if (!tmrs_clrtimer(&list, &t1, &old_head, &new_head) || old_head != 10 || new_head != 20)
        return 3;
    if (tmrs_exptimers(&list, 20, &new_head) || list != NULL || tmr_is_set(&t2))
        return 4;
    return 0;
}
CLIENT
cat > "$work/service-client.c" <<'CLIENT'
#include <minix/timers.h>
#include <minix/service_timer_helpers.h>
static void ordinary_callback(int arg) { (void)arg; }
void service_timer_client(minix_timer_t *timer, clock_t ticks)
{
    init_timer(timer);
    set_timer(timer, ticks, ordinary_callback, 0);
    expire_timers(ticks);
    cancel_timer(timer);
}
CLIENT
printf '%s\n' tmrs_clr.o tmrs_exp.o tmrs_set.o > "$work/expected-objects"
printf '%s\n' tmrs_clrtimer tmrs_exptimers tmrs_settimer > "$work/expected-imports"
for bits in 32 64; do
    case "$bits" in
        32) machine=i386; arch=i386; machdesc='Intel 80386'; emulation=elf_i386;;
        64) machine=amd64; arch=x86_64; machdesc='Advanced Micro Devices X86-64'; emulation=elf_x86_64;;
    esac
    x86_archive_model
    inc="$headers/ELF$bits"
    cmp "$root/minix/include/minix/timers.h" "$inc/minix/timers.h"
    if [ "$native_archive" = yes ]; then active_cc=clang; else active_cc=gcc; model_cc="$model_cc $model_flags"; fi
    obj="$work/obj$bits"; mkdir "$obj"
    libmake()
    {
        MAKEOBJDIR="$obj" MAKESYSPATH="$root/share/mk" \
            CPPFLAGS="-nostdinc -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE -D_MINIX_SYSTEM -D_SYSTEM -I$inc -isystem $builtin" \
            CFLAGS="-ffreestanding -fno-builtin -fno-stack-protector -fno-pie -fno-pic -std=gnu99 -Wall -Werror -O2" \
            "$nbmake" -m "$root/share/mk" -C "$root/minix/lib/libtimers" \
            MACHINE="$machine" MACHINE_ARCH="$arch" NETBSDSRCDIR="$root" \
            _SRC_TOP_OBJ_="$obj" USETOOLS=no MKUNPRIVED=yes CC="$model_cc" \
            ACTIVE_CC="$active_cc" MKPIC=no MKPROFILE=no MKDEBUG=no \
            AR="$target_ar" RANLIB="$target_ranlib" NM="${NM:-nm}" \
            LORDER="sh $root/usr.bin/lorder/lorder.sh" TSORT=tsort "$@"
    }
    libmake -V '${OBJS}' > "$work/raw"
    awk '{for(i=1;i<=NF;i++) print $i}' "$work/raw" > "$work/objects"
    sort "$work/objects" > "$work/sorted"
    cmp "$work/expected-objects" "$work/sorted"
    if ! libmake libtimers.a > "$work/compile.log" 2>&1; then
        cat "$work/compile.log"; exit 1
    fi
    x86_archive_check_compiles "$work/compile.log" 3
    "$target_ar" t "$obj/libtimers.a" > "$work/members"
    sort "$work/members" > "$work/members.sorted"
    cmp "$work/expected-objects" "$work/members.sorted"
    while IFS= read -r member; do
        "$target_ar" p "$obj/libtimers.a" "$member" > "$work/member.o"
        cmp "$obj/$member" "$work/member.o"
        "${READELF:-readelf}" -h "$work/member.o" > "$work/elf"
        grep -Eq "Class:[[:space:]]+ELF$bits" "$work/elf"
        grep -Eq "Machine:[[:space:]]+$machdesc" "$work/elf"
        grep -Eq "Type:[[:space:]]+REL" "$work/elf"
    done < "$work/members"
    x86_archive_compile -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE -D_MINIX_SYSTEM -D_SYSTEM \
        -nostdinc "-I$inc" -isystem "$builtin" -std=gnu99 -Wall -Wextra -Werror \
        -ffreestanding -fno-builtin -fno-pie -fno-pic -fno-stack-protector -O2 \
        -c "$work/client.c" -o "$work/client.o"
    "$target_ld" -m "$emulation" -r "$work/client.o" -o "$work/without.o"
    "${NM:-nm}" -u -P "$work/without.o" > "$work/raw-imports"
    awk '{print $1}' "$work/raw-imports" > "$work/imports"
    sort "$work/imports" > "$work/imports.sorted"
    cmp "$work/expected-imports" "$work/imports.sorted"
    "$target_ld" -m "$emulation" -r "$work/client.o" "$obj/libtimers.a" -o "$work/linked.o"
    "${NM:-nm}" -u -P "$work/linked.o" > "$work/undefined"
    test ! -s "$work/undefined"
    "${NM:-nm}" -g -P "$work/linked.o" > "$work/symbols"
    for sym in timer_client tmrs_clrtimer tmrs_exptimers tmrs_settimer; do
        awk -v sym="$sym" '$1==sym && $2=="T"{ok=1} END{exit !ok}' "$work/symbols"
    done
    echo "PASS: $label ELF$bits complete production libtimers archive (3 objects), staged client and missing-library control (no execution)"
    cmp "$root/minix/include/minix/service_timer_helpers.h" "$inc/minix/service_timer_helpers.h"
    sysobj="$work/service$bits"; mkdir "$sysobj"
    libsys_make()
    {
        MAKEOBJDIR="$sysobj" MAKESYSPATH="$root/share/mk" \
            CPPFLAGS="-nostdinc -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE -D_MINIX_SYSTEM -D_SYSTEM -I$inc -isystem $builtin" \
            CFLAGS="-ffreestanding -fno-builtin -fno-stack-protector -fno-pie -fno-pic -std=gnu99 -Wall -Werror -O2" \
            "$nbmake" -m "$root/share/mk" -C "$root/minix/lib/libsys" \
            MACHINE="$machine" MACHINE_ARCH="$arch" NETBSDSRCDIR="$root" \
            _SRC_TOP_OBJ_="$sysobj" USETOOLS=no MKUNPRIVED=yes CC="$model_cc" \
            ACTIVE_CC="$active_cc" MKPIC=no MKPROFILE=no MKDEBUG=no "$@"
    }
    libsys_make -V '${OBJS}' > "$work/raw"
    awk '{for(i=1;i<=NF;i++) print $i}' "$work/raw" > "$work/manifest"
    test "$(grep -Fxc timers.o "$work/manifest")" = 1
    if ! libsys_make timers.o > "$work/compile.log" 2>&1; then cat "$work/compile.log"; exit 1; fi
    x86_archive_check_compiles "$work/compile.log" 1
    "${READELF:-readelf}" -h "$sysobj/timers.o" > "$work/elf"
    grep -Eq "Class:[[:space:]]+ELF$bits" "$work/elf"
    grep -Eq "Machine:[[:space:]]+$machdesc" "$work/elf"
    grep -Eq "Type:[[:space:]]+REL" "$work/elf"
    x86_archive_compile -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE -D_MINIX_SYSTEM -D_SYSTEM \
        -nostdinc "-I$inc" -isystem "$builtin" -std=gnu99 -Wall -Wextra -Werror \
        -ffreestanding -fno-builtin -fno-pie -fno-pic -fno-stack-protector -O2 \
        -c "$work/service-client.c" -o "$work/service-client.o"
    "${NM:-nm}" -u -P "$work/service-client.o" > "$work/raw-imports"
    awk '{print $1}' "$work/raw-imports" | sort > "$work/imports"
    printf '%s\n' cancel_timer expire_timers init_timer set_timer > "$work/wanted"
    cmp "$work/wanted" "$work/imports"
    "$target_ld" -m "$emulation" -r "$work/service-client.o" "$sysobj/timers.o" -o "$work/service-without.o"
    "${NM:-nm}" -u -P "$work/service-without.o" > "$work/raw-imports"
    awk '{print $1}' "$work/raw-imports" | sort > "$work/imports"
    printf '%s\n' getticks panic sys_setalarm2 tmrs_clrtimer tmrs_exptimers tmrs_settimer > "$work/wanted"
    cmp "$work/wanted" "$work/imports"
    "$target_ld" -m "$emulation" -r "$work/service-client.o" "$sysobj/timers.o" "$obj/libtimers.a" -o "$work/service-with.o"
    "${NM:-nm}" -u -P "$work/service-with.o" > "$work/raw-imports"
    awk '{print $1}' "$work/raw-imports" | sort > "$work/imports"
    printf '%s\n' getticks panic sys_setalarm2 > "$work/wanted"
    cmp "$work/wanted" "$work/imports"
    echo "PASS: $label ELF$bits actual libsys service timer wrapper with real libtimers archive (clock/alarm/panic imports retained; no execution)"
done
