#!/bin/sh
# Native target qualification of the complete production compression libraries.
# No target execution, host library fallback or substitute allocator.
set -eu
[ "$#" -eq 2 ] || { echo "usage: $0 NBMAKE STRING_ARCHIVES | NBMAKE --manifest-only" >&2; exit 2; }
nbmake=$(command -v "$1")
case "$nbmake" in /*) ;; *) nbmake="$PWD/$nbmake";; esac
manifest_only=no
if [ "$2" = --manifest-only ]; then manifest_only=yes; else string=$(cd "$2" && pwd -P); fi
cd "$(dirname "$0")/.."; root=$PWD
. "$root/releasetools/x86-native-archive-tools.sh"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
export LC_ALL=C
if [ "$manifest_only" = no ]; then
    [ "${X86_NATIVE_NBMAKE_ARCHIVES:-no}" = yes ] || exit 2
    x86_archive_mode
    x86_archive_check_input "$string"
fi
cat > "$work/z-client.c" <<'C'
#include <zlib.h>
int ordinary_zlib(void)
{
    static const unsigned char sample[] = "123456789";
    unsigned char compressed[64], restored[sizeof sample];
    uLongf cs = sizeof compressed, rs = sizeof restored;
    unsigned int i;
    if (crc32(0, sample, sizeof sample - 1) != 0xcbf43926UL ||
        adler32(1, sample, sizeof sample - 1) != 0x091e01deUL) return 1;
    if (compress2(compressed, &cs, sample, sizeof sample, Z_BEST_COMPRESSION) != Z_OK || !cs) return 2;
    if (uncompress(restored, &rs, compressed, cs) != Z_OK || rs != sizeof sample) return 3;
    for (i = 0; i < rs; i++) if (sample[i] != restored[i]) return 4;
    return 0;
}
C
cat > "$work/bz2-client.c" <<'C'
#include <bzlib.h>
int ordinary_bzip2(void)
{
    char sample[] = "ordinary compression data 123456789 ordinary compression data";
    char compressed[256], restored[sizeof sample];
    unsigned int cs = sizeof compressed, rs = sizeof restored, i;
    if (BZ2_bzBuffToBuffCompress(compressed, &cs, sample, sizeof sample, 9, 0, 30) != BZ_OK || !cs) return 1;
    if (BZ2_bzBuffToBuffDecompress(restored, &rs, compressed, cs, 0, 0) != BZ_OK || rs != sizeof sample) return 2;
    for (i = 0; i < rs; i++) if (sample[i] != restored[i]) return 3;
    return 0;
}
C
for bits in 32 64; do
    case "$bits" in
        32) machine=i386; arch=i386; machdesc='Intel 80386';;
        64) machine=amd64; arch=x86_64; machdesc='Advanced Micro Devices X86-64';;
    esac
    sh releasetools/prepare_x86_model_headers.sh "$bits" "$work/inc$bits"
    # fcntl.h is a public installed alias, not a file in include/.
    # Use the actual sys/sys header manifest, never the build host header.
    aliases=$(MAKEOBJDIR="$work" MAKESYSPATH="$root/share/mk" \
        "$nbmake" -m "$root/share/mk" -C "$root/sys/sys" \
        MACHINE="$machine" MACHINE_ARCH="$arch" NETBSDSRCDIR="$root" \
        _SRC_TOP_OBJ_="$work" USETOOLS=no -V '${INCSYMLINKS}')
    printf "%s\n" $aliases | awk 'NR%2{src=$0;next} $0=="/usr/include/fcntl.h"{if(src!="sys/fcntl.h")bad=1;seen++} END{exit bad||seen!=1}'
    test -s "$root/sys/sys/fcntl.h"
    ln -s "$root/sys/sys/fcntl.h" "$work/inc$bits/fcntl.h"
    cmp "$root/sys/sys/fcntl.h" "$work/inc$bits/fcntl.h"
    if [ "$manifest_only" = yes ]; then
        model_cc=cc; model_flags="-m$bits -D__minix"
        target_ar=ar; target_ranlib=ranlib; target_objcopy=objcopy
        builtin=$(cc "-m$bits" -print-file-name=include)
    else
        x86_archive_model
        target_objcopy="$binutils/binutils/objcopy"
        test -x "$target_objcopy"
    fi
    for lib in z bz2; do
        case "$lib" in
            z) count=15; dist="$root/common/dist/zlib"
                imports='adler32 crc32 compress2 uncompress'
                providers="$imports deflate inflate"
                remaining='free malloc';;
            bz2) count=7; dist="$root/external/bsd/bzip2/dist"
                imports='BZ2_bzBuffToBuffCompress BZ2_bzBuffToBuffDecompress'
                providers="$imports BZ2_bzCompress BZ2_bzDecompress"
                remaining='__sF _ctype_tab_ exit fclose fdopen fflush fgetc fopen fprintf fread free fwrite malloc ungetc';;
        esac
        obj="$work/obj$bits-$lib"
        mkdir "$obj"
        libmake()
        {
            MAKEOBJDIR="$obj" MAKESYSPATH="$root/share/mk" \
                CPPFLAGS="-I$work/inc$bits -I$root/minix/include -I$root/include -I$root/sys -isystem $builtin" \
                CFLAGS="$model_flags -ffreestanding -fno-builtin -nostdinc -fno-pie -fno-pic -fno-stack-protector -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE -std=gnu99 -Wall -Wextra -Werror -O2" \
                "$nbmake" -m "$root/share/mk" -C "$root/lib/lib$lib" \
                MACHINE="$machine" MACHINE_ARCH="$arch" NETBSDSRCDIR="$root" \
                _SRC_TOP_OBJ_="$obj" USETOOLS=no MKUNPRIVED=yes \
                CC="$model_cc" ACTIVE_CC=clang AR="$target_ar" RANLIB="$target_ranlib" \
                OBJCOPY="$target_objcopy" NM="${NM:-nm}" MKPIC=no MKPROFILE=no MKLINT=no \
                LORDER="sh $root/usr.bin/lorder/lorder.sh" TSORT=tsort "$@"
        }
        sources=$(libmake -V '${SRCS}')
        for source in $sources; do
            case "$source" in *.c) ;; *) exit 1;; esac
            printf '%s.o\n' "${source%.c}"
        done | sort > "$work/expected"
        test "$(wc -l < "$work/expected")" -eq "$count"
        sort -u "$work/expected" > "$work/unique"
        cmp "$work/expected" "$work/unique"
        test "$(libmake -V USE_SSP)" = no
        if [ "$manifest_only" = yes ]; then
            echo "PASS: ELF$bits complete production lib$lib Clang manifest ($count unique members; metadata only)"
            continue
        fi
        if ! libmake "lib$lib.a" > "$work/compile.log" 2>&1; then cat "$work/compile.log"; exit 1; fi
        x86_archive_check_compiles "$work/compile.log" "$count"
        "$target_ar" t "$obj/lib$lib.a" > "$work/members"
        sort "$work/members" > "$work/members.sorted"
        cmp "$work/expected" "$work/members.sorted"
        "${READELF:-readelf}" -h "$obj/lib$lib.a" > "$work/headers"
        awk -v class="ELF$bits" -v mach="$machdesc" -v n="$count" '
            /Class:/ {classes++; if ($NF!=class) bad=1}
            /Machine:/ {machines++; sub(/^.*Machine:[[:space:]]*/, ""); if ($0!=mach) bad=1}
            END {exit bad || classes!=n || machines!=n}
        ' "$work/headers"
        while IFS= read -r member; do
            test -s "$obj/$member"
            "$target_ar" p "$obj/lib$lib.a" "$member" > "$work/member.o"
            cmp "$obj/$member" "$work/member.o"
        done < "$work/members"
        echo "PASS: actual MINIX Clang + MINIX binutils ELF$bits complete production lib$lib archive ($count objects)"
        x86_archive_compile -U_FORTIFY_SOURCE -ffreestanding -fno-builtin -fno-pie -fno-pic -nostdinc \
            -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE -I"$work/inc$bits" -I"$dist" -Iminix/include -Iinclude -Isys \
            -isystem "$builtin" -Wall -Wextra -Werror -O2 -c "$work/$lib-client.c" -o "$work/client.o"
        "${NM:-nm}" -u -P "$work/client.o" > "$work/client.imports"
        for sym in $imports; do
            awk -v sym="$sym" '$1==sym && $2=="U"{ok=1} END{exit !ok}' "$work/client.imports"
        done
        "$target_ld" -m "$emulation" -r "$work/client.o" --start-group \
            "$obj/lib$lib.a" "$string/libc-string.$bits.a" --end-group \
            -Map "$work/client.map" -o "$work/linked.o"
        grep -F "$obj/lib$lib.a(" "$work/client.map" >/dev/null
        "${NM:-nm}" -g -P "$work/linked.o" > "$work/symbols"
        for sym in $providers; do
            awk -v sym="$sym" '$1==sym && ($2=="T" || $2=="W"){ok=1} END{exit !ok}' "$work/symbols"
        done
        "${NM:-nm}" -u -P "$work/linked.o" > "$work/undefined.raw"
        awk '{print $1}' "$work/undefined.raw" | sort > "$work/undefined"
        for sym in $remaining; do printf '%s\n' "$sym"; done | sort > "$work/expected-undefined"
        cmp "$work/undefined" "$work/expected-undefined" || { cat "$work/undefined" >&2; exit 1; }
        "$target_ld" -m "$emulation" -r "$work/client.o" "$string/libc-string.$bits.a" -o "$work/without.o"
        "${NM:-nm}" -u -P "$work/without.o" > "$work/without.imports"
        for sym in $imports; do
            awk -v sym="$sym" '$1==sym && $2=="U"{ok=1} END{exit !ok}' "$work/without.imports"
        done
        echo "PASS: ELF$bits lib$lib demand client resolves compression providers; exact residual libc imports and missing-library control verified"
    done
done
