#!/bin/sh
# Qualify the entire production static libm with actual MINIX target tools.
# Manifest-only mode is a local metadata check, not a compilation.
set -eu
[ "$#" -eq 2 ] || [ "$#" -eq 3 ] || {
    echo "usage: $0 NBMAKE --manifest-only | NBMAKE RUNTIME_ARCHIVES NUMERIC_ARCHIVES" >&2
    exit 2
}
nbmake=$(command -v "$1")
case "$nbmake" in /*) ;; *) nbmake="$PWD/$nbmake";; esac
manifest_only=no
if [ "$#" -eq 2 ]; then
    test "$2" = --manifest-only || exit 2
    manifest_only=yes
else
    runtime=$(cd "$2" && pwd -P)
    numeric=$(cd "$3" && pwd -P)
fi
cd "$(dirname "$0")/.."; root=$PWD
. "$root/releasetools/x86-native-archive-tools.sh"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
export LC_ALL=C
if [ "$manifest_only" = no ]; then
    [ "${X86_NATIVE_NBMAKE_ARCHIVES:-no}" = yes ] || exit 2
    x86_archive_mode
    x86_archive_check_input "$runtime"
    x86_archive_check_input "$numeric"
fi
cat > "$work/client.c" <<'C'
#include <math.h>
int ordinary_math(double value)
{
    double integer;
    if (ceil(value) != -3.0 || floor(value) != -4.0) return 1;
    if (round(value) != -3.0 || trunc(value) != -3.0) return 2;
    if (copysign(2.0, value) != -2.0) return 3;
    if (modf(value, &integer) != -0.25 || integer != -3.0) return 4;
    if (fmax(value, 2.0) != 2.0 || fmin(value, 2.0) != -3.25) return 5;
    return 0;
}
C
for bits in 32 64; do
    case "$bits" in
        32) machine=i386; arch=i386; machdesc='Intel 80386';;
        64) machine=amd64; arch=x86_64; machdesc='Advanced Micro Devices X86-64';;
    esac
    obj="$work/obj$bits"
    mkdir "$obj"
    if [ "$manifest_only" = yes ]; then
        model_cc=cc; model_flags="-m$bits -D__minix"
        target_ar=ar; target_ranlib=ranlib; target_objcopy=objcopy
        builtin=$("${CC:-cc}" "-m$bits" -print-file-name=include)
    else
        x86_archive_model
        target_objcopy="$binutils/binutils/objcopy"
        test -x "$target_objcopy"
    fi
    sh releasetools/prepare_x86_model_headers.sh "$bits" "$work/inc$bits"
    mathmake()
    {
        MAKEOBJDIR="$obj" MAKESYSPATH="$root/share/mk" \
            CPPFLAGS="-I$work/inc$bits -I$root/minix/include -I$root/include -I$root/sys -isystem $builtin" \
            AFLAGS="$model_flags -nostdinc -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE" \
            CFLAGS="$model_flags -ffreestanding -fno-builtin -nostdinc -fno-pie -fno-pic -fno-stack-protector -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE -std=gnu99 -Wall -Wextra -Werror -O2" \
            "$nbmake" -m "$root/share/mk" -C "$root/lib/libm" \
            MACHINE="$machine" MACHINE_ARCH="$arch" NETBSDSRCDIR="$root" \
            _SRC_TOP_OBJ_="$obj" USETOOLS=no MKUNPRIVED=yes \
            CC="$model_cc" ACTIVE_CC=clang AR="$target_ar" RANLIB="$target_ranlib" \
            OBJCOPY="$target_objcopy" NM="${NM:-nm}" MKPIC=no MKPROFILE=no MKLINT=no \
            LORDER="sh $root/usr.bin/lorder/lorder.sh" TSORT=tsort "$@"
    }
    sources=$(mathmake -V '${SRCS}')
    for source in $sources; do
        case "$source" in *.c|*.S) ;; *) echo "Unexpected libm source: $source" >&2; exit 1;; esac
        printf '%s.o\n' "${source%.*}"
    done | sort > "$work/expected"
    test "$(wc -l < "$work/expected")" -eq 317
    sort -u "$work/expected" > "$work/unique"
    cmp "$work/expected" "$work/unique"
    grep -Fx fenv.o "$work/expected"
    test "$(mathmake -V USE_SSP)" = no
    flags=$(mathmake -V '${COPTS}')
    case " $flags " in *' -frounding-math '*) echo 'GCC-only rounding flag selected for Clang' >&2; exit 1;; esac
    if [ "$manifest_only" = yes ]; then
        echo "PASS: ELF$bits complete production libm Clang manifest (317 unique members; metadata only)"
        continue
    fi
    if ! mathmake libm.a > "$work/compile.log" 2>&1; then
        cat "$work/compile.log"; exit 1
    fi
    x86_archive_check_compiles "$work/compile.log" 317
    "$target_ar" t "$obj/libm.a" > "$work/members"
    sort "$work/members" > "$work/members.sorted"
    cmp "$work/expected" "$work/members.sorted"
    # Verify both the real output and every archive member, including
    # the assembly providers selected by the production Makefile.
    "${READELF:-readelf}" -h "$obj/libm.a" > "$work/headers"
    awk -v class="ELF$bits" -v mach="$machdesc" '
        /Class:/ {classes++; if ($NF!=class) bad=1}
        /Machine:/ {machines++; sub(/^.*Machine:[[:space:]]*/, ""); if ($0!=mach) bad=1}
        END {exit bad || classes!=317 || machines!=317}
    ' "$work/headers"
    while IFS= read -r member; do
        test -s "$obj/$member"
        "$target_ar" p "$obj/libm.a" "$member" > "$work/member.o"
        cmp "$obj/$member" "$work/member.o"
    done < "$work/members"
    echo "PASS: actual MINIX Clang + MINIX binutils ELF$bits complete production libm archive (317 objects)"
    # Use the already-qualified production libc numeric component and
    # compiler runtime rather than creating duplicate or stub providers.
    x86_archive_compile -U_FORTIFY_SOURCE -ffreestanding -fno-builtin -fno-pie -fno-pic -nostdinc \
        -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE -I"$work/inc$bits" -Iminix/include -Iinclude -Isys \
        -isystem "$builtin" -Wall -Wextra -Werror -O2 -c "$work/client.c" -o "$work/client.$bits.o"
    "${NM:-nm}" -u -P "$work/client.$bits.o" > "$work/client.imports"
    for sym in ceil floor round trunc copysign modf fmax fmin; do
        awk -v sym="$sym" '$1==sym && $2=="U"{ok=1} END{exit !ok}' "$work/client.imports"
    done
    "$target_ld" -m "$emulation" -r "$work/client.$bits.o" --start-group \
        "$obj/libm.a" "$numeric/libc-numeric.$bits.a" "$runtime/compiler-rt.$bits.a" \
        --end-group -Map "$work/math.map" -o "$work/linked.$bits.o"
    grep -F "$obj/libm.a(" "$work/math.map" >/dev/null
    "${NM:-nm}" -u -P "$work/linked.$bits.o" > "$work/undefined"
    test ! -s "$work/undefined" || { cat "$work/undefined" >&2; exit 1; }
    "${NM:-nm}" -g -P "$work/linked.$bits.o" > "$work/symbols"
    for sym in ceil floor round trunc copysign modf fmax fmin __fpclassifyd; do
        awk -v sym="$sym" '$1==sym && ($2=="T" || $2=="W"){ok=1} END{exit !ok}' "$work/symbols"
    done
    "$target_ld" -m "$emulation" -r "$work/client.$bits.o" \
        "$numeric/libc-numeric.$bits.a" "$runtime/compiler-rt.$bits.a" -o "$work/without-math.$bits.o"
    "${NM:-nm}" -u -P "$work/without-math.$bits.o" > "$work/without-math.imports"
    for sym in ceil floor round trunc copysign modf fmax fmin; do
        awk -v sym="$sym" '$1==sym && $2=="U"{ok=1} END{exit !ok}' "$work/without-math.imports"
    done
    echo "PASS: ELF$bits full libm demand client closes through actual numeric and compiler-rt archives; missing-libm control detected"
done
