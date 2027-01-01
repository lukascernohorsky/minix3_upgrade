#!/bin/sh
# Native target qualification of the complete production compression libraries.
# No target execution, host library fallback or substitute allocator.
# Explicit --host-model uses host compiler/binutils with target headers only.
set -eu
host_model=no
if [ "${1:-}" = --host-model ]; then host_model=yes; shift; fi
[ "$#" -eq 2 ] || { echo "usage: $0 [--host-model] NBMAKE STRING_ARCHIVES | NBMAKE --manifest-only" >&2; exit 2; }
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
archive_dir=${X86_COMPRESSION_EXPORT_DIR:-}
if [ -n "$archive_dir" ]; then
    [ "$manifest_only" = no ] || exit 2
    mkdir "$archive_dir"
    archive_dir=$(cd "$archive_dir" && pwd -P)
fi
if [ "$manifest_only" = no ]; then
    if [ "$host_model" = yes ]; then
        [ "${X86_NATIVE_NBMAKE_ARCHIVES:-no}" = no ] || exit 2
    else
        [ "${X86_NATIVE_NBMAKE_ARCHIVES:-no}" = yes ] || exit 2
    fi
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
cat > "$work/lzma-client.c" <<'C'
#include <lzma.h>
int ordinary_lzma(void)
{
    static const uint8_t sample[] = "ordinary compression data 123456789";
    uint8_t compressed[256], restored[sizeof sample];
    size_t cs = 0, ip = 0, rs = 0, i;
    uint64_t limit = UINT64_MAX;
    if (lzma_easy_buffer_encode(6, LZMA_CHECK_SHA256, NULL, sample,
        sizeof sample, compressed, &cs, sizeof compressed) != LZMA_OK || !cs) return 1;
    if (lzma_stream_buffer_decode(&limit, 0, NULL, compressed, &ip, cs,
        restored, &rs, sizeof restored) != LZMA_OK || ip != cs || rs != sizeof sample) return 2;
    for (i = 0; i < rs; i++) if (sample[i] != restored[i]) return 3;
    ip = rs = 0;
    limit = UINT64_MAX;
    if (lzma_stream_buffer_decode(&limit, 0, NULL, compressed, &ip, cs - 1,
        restored, &rs, sizeof restored) == LZMA_OK) return 4;
    compressed[cs / 2] ^= 0x01;
    ip = rs = 0;
    limit = UINT64_MAX;
    if (lzma_stream_buffer_decode(&limit, 0, NULL, compressed, &ip, cs,
        restored, &rs, sizeof restored) == LZMA_OK) return 5;
    return 0;
}
C
for bits in 32 64; do
    case "$bits" in
        32) machine=i386; arch=i386; machdesc='Intel 80386';;
        64) machine=amd64; arch=x86_64; machdesc='Advanced Micro Devices X86-64';;
    esac
    sh releasetools/prepare_x86_model_headers.sh "$bits" "$work/inc$bits"
    # fcntl.h and sha2.h are public installed aliases.
    # Use the actual sys/sys header manifest, never the build host header.
    aliases=$(MAKEOBJDIR="$work" MAKESYSPATH="$root/share/mk" \
        "$nbmake" -m "$root/share/mk" -C "$root/sys/sys" \
        MACHINE="$machine" MACHINE_ARCH="$arch" NETBSDSRCDIR="$root" \
        _SRC_TOP_OBJ_="$work" USETOOLS=no -V '${INCSYMLINKS}')
    for header in fcntl.h sha2.h; do
        printf "%s\n" $aliases | awk -v header="$header" 'NR%2{src=$0;next} $0=="/usr/include/"header{if(src!="sys/"header)bad=1;seen++} END{exit bad||seen!=1}'
        test -s "$root/sys/sys/$header"
        ln -s "$root/sys/sys/$header" "$work/inc$bits/$header"
        cmp "$root/sys/sys/$header" "$work/inc$bits/$header"
    done
    if [ "$manifest_only" = yes ]; then
        model_cc=cc; model_flags="-m$bits -D__minix"
        target_ar=ar; target_ranlib=ranlib; target_objcopy=objcopy
        builtin=$(cc "-m$bits" -print-file-name=include)
    else
        x86_archive_model
        if [ "$host_model" = yes ]; then
            target_objcopy=${OBJCOPY:-objcopy}
            case "$bits" in 32) emulation=elf_i386;; 64) emulation=elf_x86_64;; esac
            label='host compiler/binutils model'
        else
            target_objcopy="$binutils/binutils/objcopy"
            test -x "$target_objcopy"
            label='actual MINIX Clang + MINIX binutils'
        fi
    fi
    for lib in z bz2 lzma; do
        libdir="$root/lib/lib$lib"
        extra_cflags=
        case "$lib" in
            z) count=15; dist="$root/common/dist/zlib"
                imports='adler32 crc32 compress2 uncompress'
                providers="$imports deflate inflate"
                remaining='free malloc';;
            bz2) count=7; dist="$root/external/bsd/bzip2/dist"
                imports='BZ2_bzBuffToBuffCompress BZ2_bzBuffToBuffDecompress'
                providers="$imports BZ2_bzCompress BZ2_bzDecompress"
                remaining='__sF _ctype_tab_ exit fclose fdopen fflush fgetc fopen fprintf fread free fwrite malloc ungetc'
                if [ "$host_model" = yes ]; then extra_cflags=-Wno-error=implicit-fallthrough; fi;;
            lzma) count=69; libdir="$root/external/public-domain/xz/lib"
                dist="$root/external/public-domain/xz/dist/src/liblzma/api"
                imports='lzma_easy_buffer_encode lzma_stream_buffer_decode'
                providers="$imports SHA256_Init SHA256_Update SHA256_Final _SHA256_Init _SHA256_Update _SHA256_Final"
                remaining='calloc free malloc'
                # Imported older XZ fallthrough annotations are not GCC-compatible.
                if [ "$host_model" = yes ]; then extra_cflags=-Wno-error=implicit-fallthrough; fi;;
        esac
        obj="$work/obj$bits-$lib"
        mkdir "$obj"
        libmake()
        {
            MAKEOBJDIR="$obj" MAKESYSPATH="$root/share/mk" \
                CPPFLAGS="-I$work/inc$bits -I$root/minix/include -I$root/include -I$root/sys -isystem $builtin" \
                CFLAGS="$model_flags -ffreestanding -fno-builtin -nostdinc -fno-pie -fno-pic -fno-stack-protector -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE -std=gnu99 -Wall -Wextra -Werror -O2 $extra_cflags" \
                "$nbmake" -m "$root/share/mk" -C "$libdir" \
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
        echo "PASS: $label ELF$bits complete production lib$lib archive ($count objects)"
        x86_archive_compile -U_FORTIFY_SOURCE -ffreestanding -fno-builtin -fno-pie -fno-pic -nostdinc \
            -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE -I"$work/inc$bits" -I"$dist" -Iminix/include -Iinclude -Isys \
            -isystem "$builtin" -Wall -Wextra -Werror -O2 -c "$work/$lib-client.c" -o "$work/client.o"
        "${NM:-nm}" -u -P "$work/client.o" > "$work/client.imports"
        for sym in $imports; do
            awk -v sym="$sym" '$1==sym && $2=="U"{ok=1} END{exit !ok}' "$work/client.imports"
        done
        set --
        if [ "$lib" = lzma ]; then
            for source in common/lib/libc/hash/sha2/sha2.c common/lib/libc/gen/bswap64.c; do
                provider="$work/${source##*/}.o"
                x86_archive_compile -U_FORTIFY_SOURCE -ffreestanding -fno-builtin -fno-pie -fno-pic -nostdinc \
                    -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE -D_LIBC -DHAVE_SYS_ENDIAN_H=1 \
                    -I"$work/inc$bits" -Iminix/include -Iinclude -Isys -Ilib/libc/include \
                    -isystem "$builtin" -Wall -Wextra -Werror -O2 -c "$source" -o "$provider"
                set -- "$@" "$provider"
            done
        fi
        "$target_ld" -m "$emulation" -r "$work/client.o" --start-group \
            "$obj/lib$lib.a" "$string/libc-string.$bits.a" "$@" --end-group \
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
        if [ -n "$archive_dir" ]; then
            cp "$obj/lib$lib.a" "$archive_dir/lib$lib.$bits.a"
        fi
        if [ "$host_model:$bits:$lib" = yes:64:lzma ]; then
            # Only these verified host ABI-compatible providers are executed.
            # This is not a guest binary or a MINIX runtime qualification.
            printf '%s\n' 'int ordinary_lzma(void); int main(void) { return ordinary_lzma(); }' > "$work/host-main.c"
            "${CC:-cc}" -m64 -no-pie "$work/host-main.c" "$work/linked.o" -o "$work/host-lzma"
            "$work/host-lzma"
            echo 'PASS: host-ABI ELF64 production liblzma SHA256 roundtrip, truncated and damaged stream rejection'
        fi
    done
done

if [ -n "$archive_dir" ]; then x86_archive_export; fi
