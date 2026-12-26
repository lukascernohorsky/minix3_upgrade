#!/bin/sh
# Real host tools and the initial target terminfo build. This deliberately
# does not qualify setupterm.o, the complete archive, tty access or a shell.
# No target execution; the only executed programs are production host tools.
set -eu
[ "$#" -eq 2 ] || { echo "usage: $0 NBMAKE STAGED_HEADERS" >&2; exit 2; }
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
x86_archive_check_input "$headers"
hostcc=$(command -v cc)
hostar=$(command -v ar)
hostawk=$(command -v awk)
hostsed=$(command -v sed)
hostsort=$(command -v sort)
tooldir="$work/tools"
mkdir "$tooldir"
for name in compat host-mkdep binstall nbperf tic; do mkdir "$work/$name"; done
hostmake()
{
    directory=$1; shift
    MAKEOBJDIR="$work/$directory" MAKESYSPATH="$root/share/mk" \
        "$nbmake" -m "$root/share/mk" -C "$root/tools/$directory" \
        MACHINE=i386 MACHINE_ARCH=i386 NETBSDSRCDIR="$root" TOOLDIR="$tooldir" \
        USETOOLS=yes MAKECONF=/dev/null HOST_CC="$hostcc" HOST_AR="$hostar" "$@"
}
run_host()
{
    if ! hostmake "$@" > "$work/host.log" 2>&1; then cat "$work/host.log"; exit 1; fi
}
run_host compat all
hostmake compat -V '${OBJS}' > "$work/raw"
awk '{for(i=1;i<=NF;i++) print $i}' "$work/raw" | sort > "$work/expected"
test "$(wc -l < "$work/expected")" -eq 111
sort -u "$work/expected" > "$work/unique"; cmp "$work/expected" "$work/unique"
"$hostar" t "$work/compat/libnbcompat.a" > "$work/members"
sort "$work/members" > "$work/sorted"; cmp "$work/expected" "$work/sorted"
while IFS= read -r member; do
    "$hostar" p "$work/compat/libnbcompat.a" "$member" > "$work/member"
    cmp "$work/compat/$member" "$work/member"
done < "$work/members"
run_host host-mkdep all
run_host binstall COMPATOBJ="$work/compat" HOST_MKDEP_OBJ="$work/host-mkdep" all
run_host compat HOST_MKDEP_OBJ="$work/host-mkdep" INSTALL_OBJ="$work/binstall" install
cmp "$work/compat/libnbcompat.a" "$tooldir/lib/libnbcompat.a"
cmp "$work/compat/nbtool_config.h" "$tooldir/include/compat/nbtool_config.h"
cmp "$work/compat/defs.mk" "$tooldir/share/compat/defs.mk"
for program in nbperf tic; do
    run_host "$program" INSTALL="$work/binstall/xinstall" HOST_MKDEP="$work/host-mkdep/host-mkdep" \
        TOOL_AWK="$hostawk" TOOL_SED="$hostsed" TOOL_SORT="$hostsort" \
        TOOL_NBPERF="$tooldir/bin/nbperf" all install
    case "$program" in nbperf) tool=nbperf; count=6;; tic) tool=nbtic; count=3;; esac
    test -x "$tooldir/bin/$tool"
    cmp "$work/$program/$program" "$tooldir/bin/$tool"
    hostmake "$program" TOOL_NBPERF="$tooldir/bin/nbperf" -V '${OBJS}' > "$work/raw"
    awk '{for(i=1;i<=NF;i++) print $i}' "$work/raw" > "$work/objects"
    test "$(wc -l < "$work/objects")" -eq "$count"
    while IFS= read -r member; do test -s "$work/$program/$member"; done < "$work/objects"
done
echo 'PASS: production host libnbcompat (111 objects), nbperf (6 objects), nbtic (3 objects) and actual installation'
for bits in 32 64; do
    case "$bits" in
      32) machine=i386; arch=i386; machdesc='Intel 80386';;
      64) machine=amd64; arch=x86_64; machdesc='Advanced Micro Devices X86-64';;
    esac
    x86_archive_model
    inc="$headers/ELF$bits"; obj="$work/term$bits"; mkdir "$obj"
    test -L "$inc/cdbr.h" && test "$(readlink "$inc/cdbr.h")" = sys/cdbr.h
    cmp "$inc/cdbr.h" "$root/sys/sys/cdbr.h"
    if [ "$native_archive" = yes ]; then
        label='actual MINIX Clang'; active_cc=clang; target_objcopy="$binutils/binutils/objcopy"
    else
        label='host-model GCC'; active_cc=gcc; target_objcopy=objcopy; model_cc="$model_cc -m$bits"
    fi
    termmake()
    {
        MAKEOBJDIR="$obj" MAKESYSPATH="$root/share/mk" \
            CPPFLAGS="-I$inc -isystem $builtin" \
            CFLAGS="$model_flags -ffreestanding -fno-builtin -nostdinc -fno-pie -fno-pic -fno-stack-protector -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE -std=gnu99 -Wall -Werror -O2" \
            "$nbmake" -m "$root/share/mk" -C "$root/lib/libterminfo" \
            MACHINE="$machine" MACHINE_ARCH="$arch" NETBSDSRCDIR="$root" \
            _SRC_TOP_OBJ_="$obj" TOOLDIR="$tooldir" USETOOLS=no MKUNPRIVED=yes MAKECONF=/dev/null \
            CC="$model_cc" ACTIVE_CC="$active_cc" AR="$target_ar" RANLIB="$target_ranlib" \
            OBJCOPY="$target_objcopy" NM="${NM:-nm}" MKPIC=no MKPROFILE=no MKLINT=no \
            LORDER="sh $root/usr.bin/lorder/lorder.sh" TSORT=tsort \
            TOOL_AWK="$hostawk" TOOL_SED="$hostsed" TOOL_SORT="$hostsort" \
            TOOL_NBPERF="$tooldir/bin/nbperf" TOOL_TIC="$tooldir/bin/nbtic" "$@"
    }
    termmake -V '${OBJS}' > "$work/raw"
    awk '{for(i=1;i<=NF;i++) print $i}' "$work/raw" | sort > "$work/actual"
    printf '%s\n' term.o ti.o setupterm.o curterm.o tparm.o tputs.o hash.o compile.o termcap.o | sort > "$work/expected"
    cmp "$work/actual" "$work/expected"
    if ! termmake term.o ti.o curterm.o tparm.o tputs.o hash.o compile.o termcap.o > "$work/target.log" 2>&1; then
        cat "$work/target.log"; exit 1
    fi
    x86_archive_check_compiles "$work/target.log" 8
    for name in term ti curterm tparm tputs hash compile termcap; do
        "${READELF:-readelf}" -h "$obj/$name.o" > "$work/elf"
        grep -Eq "Class:[[:space:]]+ELF$bits" "$work/elf"
        grep -Eq "Machine:[[:space:]]+$machdesc" "$work/elf"
        grep -Eq "Type:[[:space:]]+REL" "$work/elf"
    done
    test ! -e "$obj/setupterm.o" && test ! -e "$obj/libterminfo.a"
    for generated in hash.c termcap_hash.c compiled_terms.c; do test -s "$obj/$generated"; done
    cmp "$work/tic/hash.c" "$obj/hash.c"
    for name in ansi dumb minix xterm; do grep -F "\"$name\"," "$obj/compiled_terms.c" >/dev/null; done
    echo "PASS: $label ELF$bits eight of nine production terminfo objects (setupterm and full archive not qualified)"
done
for generated in hash.c termcap_hash.c compiled_terms.c; do
    cmp "$work/term32/$generated" "$work/term64/$generated"
done
echo 'PASS: actual production terminfo generators emit identical hash, termcap and compiled terminal tables for both x86 paths'
