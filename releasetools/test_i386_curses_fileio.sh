#!/bin/sh
# The serialized-window version must be generated from the production
# shlib_version, never selected from a stale tracked source header.
set -eu
[ "$#" -eq 1 ] || { echo "usage: $0 NBMAKE" >&2; exit 2; }
nbmake=$(command -v "$1")
case "$nbmake" in /*) ;; *) nbmake="$PWD/$nbmake";; esac
cd "$(dirname "$0")/.."; root=$PWD
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
hostawk=$(command -v awk)
source="$root/lib/libcurses"
test ! -e "$source/fileio.h"
mkdir "$work/obj"
"$hostawk" -f "$source/genfileioh.awk" < "$source/shlib_version" > "$work/expected"
test -s "$work/expected"
for pass in first repeat; do
    MAKEOBJDIR="$work/obj" MAKESYSPATH="$root/share/mk" "$nbmake" -m "$root/share/mk" \
        -C "$source" MACHINE=i386 MACHINE_ARCH=i386 NETBSDSRCDIR="$root" \
        USETOOLS=no MAKECONF=/dev/null TOOL_AWK="$hostawk" fileio.h
    test ! -e "$source/fileio.h"
    test -s "$work/obj/fileio.h"
    cmp "$work/expected" "$work/obj/fileio.h"
done
printf 'PASS: i386 production curses fileio version generated in private object directory\n'
