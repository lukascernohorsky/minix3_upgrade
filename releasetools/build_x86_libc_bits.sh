#!/bin/sh
# Build the standalone libc bit-operation archive against target headers.
# No host libc, target startup or executable is linked.
set -eu
LC_ALL=C
export LC_ALL
[ "$#" -eq 2 ] && [ -d "$2" ] || {
    echo "usage: $0 32|64|both existing-output-directory" >&2
    exit 2
}
case "$1" in
    32|64) models=$1 ;;
    both) models='32 64' ;;
    *) echo "invalid libc bit-operation target" >&2; exit 2 ;;
esac
out=$(cd "$2" && pwd -P)
root=$(cd "$(dirname "$0")/.." && pwd -P)
case "$out" in
    "$root"|"$root/"*) echo "choose an output directory outside the source tree" >&2; exit 2 ;;
esac
for bits in $models; do
    case "$bits" in
        32) name=obj.i386 ;;
        64) name=obj.amd64 ;;
    esac
    [ ! -e "$out/$name" ] && [ ! -L "$out/$name" ] || {
        echo "$out/$name already exists; choose a fresh object directory" >&2
        exit 2
    }
done
work=$(mktemp -d "$out/.libc-bits-nbmake.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
sh "$root/releasetools/bootstrap_nbmake.sh" "$work"
for bits in $models; do
    case "$bits" in
        32) name=obj.i386; machine="Intel 80386"; native_count=popcount32 ;;
        64) name=obj.amd64; machine="Advanced Micro Devices X86-64"; native_count=popcount64 ;;
    esac
    objdir="$out/$name"
    mkdir "$objdir"
    inc="$objdir/target-headers"
    sh "$root/releasetools/prepare_x86_model_headers.sh" "$bits" "$inc"
    (
        cd "$objdir"
        unset MAKEFLAGS MAKEOBJDIR MAKEOBJDIRPREFIX
        makebits()
        {
            "$work/nbmake" -r -f "$root/releasetools/Makefile.x86-libc-bits" \
                SRCROOT="$root" BITS="$bits" MODEL_HEADERS="$inc" "$@"
        }
        check_object()
        {
            "${READELF:-readelf}" -h "$1" > "$work/header.txt"
            grep -Eq "Class:[[:space:]]+ELF$bits" "$work/header.txt"
            grep -Eq "Machine:[[:space:]]+$machine" "$work/header.txt"
            grep -Eq "Type:[[:space:]]+REL" "$work/header.txt"
        }
        makebits CC="${CC:-cc}" AR="${AR:-ar}" LD="${LD:-ld}" all
        makebits CC=false AR=false LD=false all
        sources=$(makebits -V BIT_SRCS)
        test -n "$sources"
        archive="libminix-bits.$bits.a"
        : > "$work/members"
        : > "$work/symbols"
        for src in $sources; do
            obj="${src##*/}"
            obj="${obj%.c}.$bits.o"
            check_object "$obj"
            test -s "$obj.d"
            printf '%s\n' "$obj" >> "$work/members"
            "${AR:-ar}" p "$archive" "$obj" > "$work/member.o"
            cmp "$obj" "$work/member.o"
            "${NM:-nm}" -g --defined-only -P "$obj" > "$work/object-symbols"
            awk -v member="$obj" 'NF >= 2 { print $1, member }' \
                "$work/object-symbols" >> "$work/symbols"
            echo "PASS: ELF$bits target libc bit object $src"
        done
        set -- $sources
        count=$#
        set -- ./*.o
        test "$#" -eq "$count"
        "${AR:-ar}" t "$archive" > "$work/actual-members"
        cmp "$work/members" "$work/actual-members"
        "${NM:-nm}" -s "$archive" > "$work/archive-symbols"
        awk '$2 == "in" && NF == 3 { print $1, $3 }' \
            "$work/archive-symbols" | sort > "$work/actual-symbols"
        sort "$work/symbols" > "$work/expected-symbols"
        cmp "$work/expected-symbols" "$work/actual-symbols"
        # popcountl is the native-width alias; verify which production
        # member actually supplies it for each target, independently of
        # the consumer's set of names.
        grep -Fx "popcountl $native_count.$bits.o" "$work/actual-symbols"
        grep -Fx "popcountll popcount64.$bits.o" "$work/actual-symbols"
        echo "PASS: ELF$bits deterministic libc bit archive ($count members) and native-width alias map"

        consumer="consumer/libc-bits.$bits.o"
        link="consumer/libc-bits.$bits.rel"
        test -s "$consumer.d"
        check_object "$consumer"
        check_object "$link"
        printf '%s\n' ffs ffsl ffsll popcount popcount32 popcount64 popcountl popcountll \
            | sort > "$work/expected-imports"
        "${NM:-nm}" -u -P "$consumer" > "$work/consumer-imports"
        awk '$2 == "U" { print $1 }' "$work/consumer-imports" | sort > "$work/actual-imports"
        cmp "$work/expected-imports" "$work/actual-imports"
        # Unlike driver cores, these pure routines must have no residual
        # undefined references after the archive-only relocatable link.
        "${NM:-nm}" -u -P "$link" > "$work/link-imports"
        test ! -s "$work/link-imports"
        "${NM:-nm}" -g --defined-only -P "$consumer" > "$work/consumer-definitions"
        awk 'NF >= 2 { print $1 }' "$work/consumer-definitions" > "$work/all-definitions"
        awk '{ print $1 }' "$work/expected-symbols" >> "$work/all-definitions"
        sort -u "$work/all-definitions" > "$work/expected-definitions"
        "${NM:-nm}" -g --defined-only -P "$link" > "$work/link-definitions"
        awk 'NF >= 2 { print $1 }' "$work/link-definitions" | sort -u > "$work/actual-definitions"
        cmp "$work/expected-definitions" "$work/actual-definitions"
        echo "PASS: ELF$bits archive-only libc bit consumer resolves eight public references without unresolved symbols"
    )
done
