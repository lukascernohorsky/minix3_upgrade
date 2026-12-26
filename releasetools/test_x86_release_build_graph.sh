#!/bin/sh
# Query the actual production build graph without starting a release.
# No target execution: architecture readiness remains enforced by build.sh.
set -eu
[ "$#" -eq 1 ] || { echo "usage: $0 PATH_TO_HOST_NBMAKE" >&2; exit 2; }
nbmake=$(command -v "$1")
case "$nbmake" in /*) ;; *) nbmake="$PWD/$nbmake";; esac
cd "$(dirname "$0")/.."
root=$PWD
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
export LC_ALL=C

query()
{
    dir=$1
    shift
    MAKESYSPATH="$root/share/mk" "$nbmake" -m "$root/share/mk" -C "$root/$dir" \
        MACHINE="$machine" MACHINE_ARCH="$arch" NETBSDSRCDIR="$root" \
        _SRC_TOP_OBJ_="$work/obj.$bits" DESTDIR="$work/dest.$bits" \
        TOOLDIR="$work/tools.$bits" MAKECONF=/dev/null USETOOLS=yes \
        MKOBJDIRS=yes HAVE_GOLD=no "$@"
}
normalize()
{
    awk '{ for (i=1; i<=NF; i++) print $i }'
}
# Preserve order in the production graph; strip only the explicitly
# unqualified i386-specific library group for the shared comparison.
shared_libraries()
{
    awk '$0 !~ /^(\.\.\/minix\/lib\/)?lib(acpi|hgfs|vassert|vboxfs|virtio)$/'
}
for bits in 32 64; do
    case "$bits" in
      32) machine=i386; arch=i386; triple=i586-elf32-minix;;
      64) machine=amd64; arch=x86_64; triple=x86_64-elf64-minix;;
    esac
    mkdir "$work/obj.$bits"
    test "$(query . -V '${MKZFS}')" = no
    test "$(query . -V '${MACHINE_GNU_PLATFORM}')" = "$triple"
    test "$(query . -V '${DESTDIR}')" = "$work/dest.$bits"
    test "$(query . -V '${TOOLDIR}')" = "$work/tools.$bits"
    query . -V '${BUILDTARGETS}' > "$work/raw"
    normalize < "$work/raw" > "$work/build.$bits"
    awk '
      $0=="do-tools" {tools=NR}
      $0=="do-distrib-dirs" {dirs=NR}
      $0=="includes" {headers=NR}
      $0=="do-lib" {libs=NR}
      $0=="do-build" {world=NR}
      END {exit !(tools && tools<dirs && dirs<headers &&
                   headers<libs && libs<world)}
    ' "$work/build.$bits"

    for dir in include lib minix minix/lib bin usr.bin sbin usr.sbin libexec; do
        name=$(printf '%s' "$dir" | tr / _)
        query "$dir" -V '${SUBDIR}' > "$work/raw"
        normalize < "$work/raw" > "$work/$name.$bits"
        test -s "$work/$name.$bits"
    done
    # The actual library ordering must retain both barriers, not merely
    # mention the libraries somewhere in SUBDIR.
    awk '
      $0=="csu" {csu=NR}
      $0=="../minix/lib/libsys" {sys=NR}
      $0=="../minix/lib/libmthread" {thread=NR}
      $0=="libc" {libc=NR}
      $0=="libm" {math=NR}
      $0==".WAIT" {waits[NR]=1}
      END {
        a=b=c=0
        for(i in waits) {
          if(i+0>csu && i+0<sys) a=1
          if(i+0>thread && i+0<libc) b=1
          if(i+0>libc && i+0<math) c=1
        }
        exit !(csu && csu<sys && sys<thread && thread<libc &&
               libc<math && a && b && c)
      }
    ' "$work/lib.$bits"
    for lib in lib minix_lib; do
        shared_libraries < "$work/$lib.$bits" > "$work/$lib.shared.$bits"
        awk '$0 ~ /^(\.\.\/minix\/lib\/)?lib(acpi|hgfs|vassert|vboxfs|virtio)$/ {
          sub(/^.*\//,""); print
        }' "$work/$lib.$bits" | sort > "$work/$lib.extra.$bits"
    done
    query lib -V '${SUBDIR}' MKZFS=yes > "$work/zfs.raw"
    normalize < "$work/zfs.raw" > "$work/zfs.$bits"
    # Explicit future opt-in still selects the inherited libraries.
    for name in libavl libnvpair libumem libuutil libzfs libzpool; do
        entry="../external/cddl/osnet/lib/$name"
        if grep -Fx "$entry" "$work/lib.$bits"; then
            echo "Unexpected default ZFS library: $entry" >&2; exit 1
        fi
        grep -Fx "$entry" "$work/zfs.$bits" >/dev/null
    done
    test "$(query lib/csu -V '${ARCHDIR}')" = "$root/lib/csu/arch/$arch"
    query lib/csu -V '${CPPFLAGS}' > "$work/raw"
    normalize < "$work/raw" > "$work/csu.flags.$bits"
    grep -Fx -- "-DELFSIZE=$bits" "$work/csu.flags.$bits" >/dev/null
    query lib/csu -V '${OBJS}' > "$work/raw"
    normalize < "$work/raw" > "$work/csu.$bits"
    for obj in crt0.o gcrt0.o crti.o crtn.o crtbegin.o crtend.o sysident.o crtbeginS.o; do
        test "$(grep -Fxc "$obj" "$work/csu.$bits")" -eq 1
    done
    # Query the complete production libc object list, not a component
    # archive. The native AMD64 syscall make fragment is still absent.
    # Never substitute a partial source list or a synthetic fragment.
    if [ "$bits" -eq 64 ] && [ ! -f "$root/minix/lib/libc/arch/x86_64/sys/Makefile.inc" ]; then
        echo "NOT QUALIFIED: AMD64 complete libc manifest requires the native syscall make fragment"
    else
        query lib/libc -V '${OBJS}' > "$work/raw"
        normalize < "$work/raw" > "$work/libc.objects.$bits"
        test -s "$work/libc.objects.$bits"
        LC_ALL=C sort "$work/libc.objects.$bits" > "$work/libc.sorted.$bits"
        LC_ALL=C sort -u "$work/libc.objects.$bits" > "$work/libc.unique.$bits"
        cmp "$work/libc.sorted.$bits" "$work/libc.unique.$bits"
        for obj in daemon.o nsap_addr.o strlen.o printf.o malloc.o read.o write.o _exit.o; do
            test "$(grep -Fxc "$obj" "$work/libc.objects.$bits")" -eq 1
        done
        if [ "$bits" -eq 32 ]; then
            for obj in _ipc.o ucontext.o; do
                test "$(grep -Fxc "$obj" "$work/libc.objects.$bits")" -eq 1
            done
        fi
        printf 'PASS: actual %s complete libc object manifest (%s unique targets; no build)\n' \
            "$machine" "$(wc -l < "$work/libc.unique.$bits" | tr -d ' ')"
    fi
    test ! -e "$work/dest.$bits"
    test ! -e "$work/tools.$bits"
    echo "PASS: real $machine/$arch build graph, library order and startup selection"
done
printf '%s\n' libacpi libhgfs libvassert libvboxfs libvirtio > "$work/known"
for lib in lib minix_lib; do
    cmp "$work/known" "$work/$lib.extra.32"
    test ! -s "$work/$lib.extra.64"
    cmp "$work/$lib.shared.32" "$work/$lib.shared.64"
    printf 'Shared library manifest %s: %s entries\n' "$lib" "$(wc -l < "$work/$lib.shared.64" | tr -d ' ')"
done
for name in build include minix bin usr.bin sbin usr.sbin libexec csu; do
    cmp "$work/$name.32" "$work/$name.64"
    printf 'Shared manifest %s: %s entries\n' "$name" "$(wc -l < "$work/$name.64" | tr -d ' ')"
done
echo "PASS: shared release graph, five explicit i386 library exclusions, ZFS opt-in only"
