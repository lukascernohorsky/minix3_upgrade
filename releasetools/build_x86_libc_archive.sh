#!/bin/sh
# Build an explicit standalone libc cohort against target headers.
# No host libc, target startup or executable is linked.
set -eu
LC_ALL=C
export LC_ALL
[ "$#" -eq 3 ] && [ -d "$3" ] || {
    echo "usage: $0 bits|strings|sort|fpclass|length|wsearch|swab|magnitude|division|disklabel 32|64|both existing-output-directory" >&2
    exit 2
}
case "$1" in
    bits|strings|sort|fpclass|length|wsearch|swab|magnitude|division|disklabel) cohort=$1 ;;
    *) echo "invalid libc archive cohort" >&2; exit 2 ;;
esac
shift
case "$1" in
    32|64) models=$1 ;;
    both) models='32 64' ;;
    *) echo "invalid libc archive target" >&2; exit 2 ;;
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
work=$(mktemp -d "$out/.libc-archive-nbmake.XXXXXXXX")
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
        makelibc()
        {
            "$work/nbmake" -r -f "$root/releasetools/Makefile.x86-libc-archive" \
                SRCROOT="$root" BITS="$bits" MODEL_HEADERS="$inc" COHORT="$cohort" "$@"
        }
        check_object()
        {
            "${READELF:-readelf}" -h "$1" > "$work/header.txt"
            grep -Eq "Class:[[:space:]]+ELF$bits" "$work/header.txt"
            grep -Eq "Machine:[[:space:]]+$machine" "$work/header.txt"
            grep -Eq "Type:[[:space:]]+REL" "$work/header.txt"
        }
        makelibc CC="${CC:-cc}" AR="${AR:-ar}" LD="${LD:-ld}" all
        makelibc CC=false AR=false LD=false all
        sources=$(makelibc -V LIBC_SRCS)
        test -n "$sources"
        archive="libminix-$cohort.$bits.a"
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
            if [ "$cohort" = disklabel ]; then
                echo "PASS: ELF$bits target libutil disklabel object $src"
            else
                echo "PASS: ELF$bits target libc $cohort object $src"
            fi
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
        if [ "$cohort" = bits ]; then
            # Verify which production member supplies the native-width alias.
            grep -Fx "popcountl $native_count.$bits.o" "$work/actual-symbols"
            grep -Fx "popcountll popcount64.$bits.o" "$work/actual-symbols"
            echo "PASS: ELF$bits deterministic libc bit archive ($count members) and native-width alias map"
        elif [ "$cohort" = strings ]; then
            # The C portable memcpy leaf is an internal archive dependency,
            # not a direct import supplied by the consumer.
            grep -Fx "memcpy memcpy.$bits.o" "$work/actual-symbols"
            grep -Fx "a64l a64l.$bits.o" "$work/actual-symbols"
            grep -Fx "l64a l64a.$bits.o" "$work/actual-symbols"
            grep -Fx "l64a_r l64a.$bits.o" "$work/actual-symbols"
            "${NM:-nm}" -u -P "mempcpy.$bits.o" > "$work/mempcpy-imports"
            "${NM:-nm}" -u -P "wmemcpy.$bits.o" > "$work/wmemcpy-imports"
            grep -Eq '^memcpy[[:space:]]+U([[:space:]]|$)' "$work/mempcpy-imports"
            grep -Eq '^memcpy[[:space:]]+U([[:space:]]|$)' "$work/wmemcpy-imports"
            echo "PASS: ELF$bits deterministic libc string/radix64 archive ($count members) and native memcpy dependency"
        elif [ "$cohort" = sort ]; then
            grep -Fx "qsort qsort.$bits.o" "$work/actual-symbols"
            grep -Fx "qsort_r qsort.$bits.o" "$work/actual-symbols"
            grep -Fx "bsearch bsearch.$bits.o" "$work/actual-symbols"
            # Verify each actual source object stands alone without a
            # runtime allocator or any other unresolved dependency.
            for obj in "qsort.$bits.o" "bsearch.$bits.o"; do
                "${NM:-nm}" -u -P "$obj" > "$work/sort-imports"
                test ! -s "$work/sort-imports"
            done
            echo "PASS: ELF$bits deterministic libc sort/search archive ($count members) without external dependencies"
        elif [ "$cohort" = fpclass ]; then
            for symbol in fpclassifyl isfinitel isinfl isnanl; do
                grep -Fx "__$symbol $symbol.$bits.o" "$work/actual-symbols"
            done
            grep -Fx "__signbitl signbitl_ieee754.$bits.o" "$work/actual-symbols"
            for obj in "fpclassifyl.$bits.o" "isfinitel.$bits.o" "isinfl.$bits.o" \
                "isnanl.$bits.o" "signbitl_ieee754.$bits.o"; do
                "${NM:-nm}" -u -P "$obj" > "$work/fpclass-imports"
                test ! -s "$work/fpclass-imports"
            done
            echo "PASS: ELF$bits deterministic libc floating classification archive ($count members) without external dependencies"
        elif [ "$cohort" = length ]; then
            for symbol in strnlen wcsnlen; do
                grep -Fx "$symbol $symbol.$bits.o" "$work/actual-symbols"
                "${NM:-nm}" -u -P "$symbol.$bits.o" > "$work/length-imports"
                test ! -s "$work/length-imports"
            done
            echo "PASS: ELF$bits deterministic libc bounded length archive ($count members)"
        elif [ "$cohort" = wsearch ]; then
            for symbol in wcschr wcsrchr wmemchr wmemcmp wcscmp wcsncmp wcslen wcsspn memset wcscpy wcscat wcsncat wmemset wcslcpy memmove; do
                grep -Fx "$symbol $symbol.$bits.o" "$work/actual-symbols"
                "${NM:-nm}" -u -P "$symbol.$bits.o" > "$work/wsearch-imports"
                test ! -s "$work/wsearch-imports"
            done
            grep -Fx "wcsstr wcsstr.$bits.o" "$work/actual-symbols"
            "${NM:-nm}" -u -P "wcsstr.$bits.o" > "$work/wsearch-imports"
            awk '$2 == "U" { print $1 }' "$work/wsearch-imports" > "$work/wsearch-names"
            printf '%s\n' wcslen > "$work/wsearch-expected"
            cmp "$work/wsearch-expected" "$work/wsearch-names"
            for symbol in wcscspn wcspbrk; do
                grep -Fx "$symbol $symbol.$bits.o" "$work/actual-symbols"
                "${NM:-nm}" -u -P "$symbol.$bits.o" > "$work/wsearch-imports"
                awk '$2 == "U" { print $1 }' "$work/wsearch-imports" | sort > "$work/wsearch-names"
                if [ "$symbol" = wcscspn ]; then dep=wcslen; else dep=wcschr; fi
                # Fixed-size zeroing may be emitted inline or call memset,
                # depending on the host compiler. Require the actual search
                # dependency, and permit only the internal memset alternative.
                if grep -Fxq memset "$work/wsearch-names"; then
                    printf '%s\n' memset "$dep" | sort > "$work/wsearch-expected"
                else
                    printf '%s\n' "$dep" > "$work/wsearch-expected"
                fi
                if ! cmp "$work/wsearch-expected" "$work/wsearch-names"; then
                    printf 'unexpected ELF%s imports for %s:\n' "$bits" "$symbol" >&2
                    cat "$work/wsearch-imports" >&2
                    exit 1
                fi
            done
            grep -Fx "wcsncpy wcsncpy.$bits.o" "$work/actual-symbols"
            "${NM:-nm}" -u -P "wcsncpy.$bits.o" > "$work/wsearch-imports"
            if [ -s "$work/wsearch-imports" ]; then
                # A compiler may lower the trailing zero padding to memset.
                awk '$2 == "U" { print $1 }' "$work/wsearch-imports" > "$work/wsearch-names"
                printf '%s\n' memset > "$work/wsearch-expected"
                cmp "$work/wsearch-expected" "$work/wsearch-names"
            fi
            for symbol in wcslcat wmemmove; do
                grep -Fx "$symbol $symbol.$bits.o" "$work/actual-symbols"
                "${NM:-nm}" -u -P "$symbol.$bits.o" > "$work/wsearch-imports"
                awk '$2 == "U" { print $1 }' "$work/wsearch-imports" > "$work/wsearch-names"
                if [ "$symbol" = wcslcat ]; then dep=wcslen; else dep=memmove; fi
                printf '%s\n' "$dep" > "$work/wsearch-expected"
                cmp "$work/wsearch-expected" "$work/wsearch-names"
            done
            echo "PASS: ELF$bits deterministic libc wide string archive ($count members)"
        elif [ "$cohort" = swab ]; then
            grep -Fx "swab swab.$bits.o" "$work/actual-symbols"
            "${NM:-nm}" -u -P "swab.$bits.o" > "$work/swab-imports"
            test ! -s "$work/swab-imports"
            echo "PASS: ELF$bits deterministic libc byte-pair archive ($count member)"
        elif [ "$cohort" = magnitude ]; then
            for symbol in abs labs llabs imaxabs; do
                grep -Fx "$symbol $symbol.$bits.o" "$work/actual-symbols"
                "${NM:-nm}" -u -P "$symbol.$bits.o" > "$work/magnitude-imports"
                test ! -s "$work/magnitude-imports"
            done
            echo "PASS: ELF$bits deterministic libc integer magnitude archive ($count members)"
        elif [ "$cohort" = division ]; then
            symbols="div ldiv"
            if [ "$bits" = 64 ]; then symbols="$symbols lldiv imaxdiv"; fi
            for symbol in $symbols; do
                grep -Fx "$symbol $symbol.$bits.o" "$work/actual-symbols"
                "${NM:-nm}" -u -P "$symbol.$bits.o" > "$work/division-imports"
                test ! -s "$work/division-imports"
            done
            echo "PASS: ELF$bits deterministic libc integer division archive ($count members)"
        else
            grep -Fx "disklabel_dkcksum disklabel_dkcksum.$bits.o" "$work/actual-symbols"
            "${NM:-nm}" -u -P "disklabel_dkcksum.$bits.o" > "$work/disklabel-imports"
            test ! -s "$work/disklabel-imports"
            echo "PASS: ELF$bits deterministic libutil disk-label checksum archive ($count member) without external dependencies"
        fi
        consumer="consumer/libc-$cohort.$bits.o"
        link="consumer/libc-$cohort.$bits.rel"
        test -s "$consumer.d"
        check_object "$consumer"
        check_object "$link"
        if [ "$cohort" = bits ]; then
            printf '%s\n' ffs ffsl ffsll popcount popcount32 popcount64 popcountl popcountll
        elif [ "$cohort" = strings ]; then
            printf '%s\n' a64l l64a l64a_r mempcpy strchrnul wmemcpy wmempcpy
        elif [ "$cohort" = sort ]; then
            printf '%s\n' qsort qsort_r bsearch
        elif [ "$cohort" = fpclass ]; then
            printf '%s\n' __fpclassifyl __isfinitel __isinfl __isnanl __signbitl
        elif [ "$cohort" = length ]; then
            printf '%s\n' strnlen wcsnlen
        elif [ "$cohort" = wsearch ]; then
            printf '%s\n' wcschr wcsrchr wmemchr wmemcmp wcscmp wcsncmp wcslen wcsspn wcsstr wcscspn wcspbrk memset wcscpy wcsncpy wcscat wcsncat wmemset wcslcpy wcslcat wmemmove memmove
        elif [ "$cohort" = swab ]; then
            printf '%s\n' swab
        elif [ "$cohort" = magnitude ]; then
            printf '%s\n' abs labs llabs imaxabs
        elif [ "$cohort" = division ]; then
            printf '%s\n' div ldiv
            if [ "$bits" = 64 ]; then printf '%s\n' lldiv imaxdiv; fi
        else
            printf '%s\n' disklabel_dkcksum
        fi | sort > "$work/expected-imports"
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
        if [ "$cohort" = bits ]; then
            echo "PASS: ELF$bits archive-only libc bit consumer resolves eight public references without unresolved symbols"
        elif [ "$cohort" = strings ]; then
            echo "PASS: ELF$bits archive-only libc string/radix64 consumer resolves seven public references and native memcpy without unresolved symbols"
        elif [ "$cohort" = sort ]; then
            echo "PASS: ELF$bits archive-only libc sort/search consumer resolves three public references without unresolved symbols"
        elif [ "$cohort" = fpclass ]; then
            echo "PASS: ELF$bits archive-only libc floating classification consumer resolves five typed references without unresolved symbols"
        elif [ "$cohort" = length ]; then
            echo "PASS: ELF$bits archive-only libc bounded length consumer resolves two public references without unresolved symbols"
        elif [ "$cohort" = wsearch ]; then
            echo "PASS: ELF$bits archive-only libc wide string consumer resolves twenty-one public references without unresolved symbols"
        elif [ "$cohort" = swab ]; then
            echo "PASS: ELF$bits archive-only libc byte-pair consumer resolves typed reference without unresolved symbols"
        elif [ "$cohort" = magnitude ]; then
            echo "PASS: ELF$bits archive-only libc integer magnitude consumer resolves four public references without unresolved symbols"
        elif [ "$cohort" = division ]; then
            echo "PASS: ELF$bits archive-only libc integer division consumer resolves typed references without unresolved symbols"
        else
            echo "PASS: ELF$bits archive-only libutil disk-label checksum consumer resolves typed reference without unresolved symbols"
        fi
    )
done
