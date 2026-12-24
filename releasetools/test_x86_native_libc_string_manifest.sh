#!/bin/sh
# Compile the assembly providers selected by the real libc string makefile.
# These are relocatable native target archives, never guest executables.
set -eu
[ "$#" -eq 1 ] || { echo "usage: $0 PATH_TO_NBMAKE" >&2; exit 2; }
nbmake=$(command -v "$1")
case "$nbmake" in /*) ;; *) nbmake="$PWD/$nbmake";; esac
cd "$(dirname "$0")/.."
root=$PWD
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
export LC_ALL=C
case "${X86_BINUTILS32:-}:${X86_BINUTILS64:-}" in
    :) ;;
    :*|*:) echo "Specify both MINIX binutils directories" >&2; exit 2;;
esac

for bits in 32 64; do
    case "$bits" in
      32) model=i386; triple=i586-elf32-minix; emulation=elf_i386; machine='Intel 80386'; width=4;;
      64) model=x86_64; triple=x86_64-elf64-minix; emulation=elf_x86_64; machine='Advanced Micro Devices X86-64'; width=8;;
    esac
    cat > "$work/manifest.mk" <<MAKE
ARCHDIR=$root/lib/libc/arch/$model
.include "$root/lib/libc/string/Makefile.inc"
MAKE
    sources=$("$nbmake" -r -f "$work/manifest.mk" -V '${SRCS:M*.S}')
    removed=$("$nbmake" -r -f "$work/manifest.mk" -V NO_SRCS)
    test -n "$sources"
    printf 'ELF%s production string assembly: %s\n' "$bits" "$sources"
    case "$bits" in
      32) test -z "$removed";;
      64) test "$removed" = bzero.c;;
    esac
    sh releasetools/prepare_x86_model_headers.sh "$bits" "$work/inc$bits"
    target_ld=${LD:-ld}
    target_ar=${AR:-ar}
    target_ranlib=${RANLIB:-ranlib}
    if [ -n "${X86_BINUTILS32:-}" ]; then
        case "$bits" in
          32) binutils=$X86_BINUTILS32; emulation=elf_i386_minix;;
          64) binutils=$X86_BINUTILS64; emulation=elf_x86_64_minix;;
        esac
        target_ld="$binutils/ld/ld-new"
        target_ar="$binutils/binutils/ar"
        target_ranlib="$binutils/binutils/ranlib"
        for exe in "$target_ld" "$target_ar" "$target_ranlib"; do test -x "$exe"; done
    fi
    compile()
    {
        if [ -n "${X86_TARGET_CLANG:-}" ]; then
            "$X86_TARGET_CLANG" -target "$triple" -fintegrated-as \
                -ffreestanding -fno-builtin -nostdinc -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE -D_LIBC \
                "-I$work/inc$bits" -Iminix/include -Iinclude -Isys -Icommon/include \
                "-Icommon/lib/libc/arch/$model/string" "$@"
        else
            compat=
            if [ -n "${X86_BINUTILS32:-}" ]; then compat=-Wa,-mrelax-relocations=no; fi
            "${CC:-cc}" "-m$bits" $compat -ffreestanding -fno-builtin -nostdinc \
                -D__minix -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE -D_LIBC \
                "-I$work/inc$bits" -Iminix/include -Iinclude -Isys -Icommon/include \
                "-Icommon/lib/libc/arch/$model/string" "$@"
        fi
    }
    mkdir "$work/objects$bits"
    set --
    for file in $sources; do
        source=
        for dir in "lib/libc/arch/$model/string" lib/libc/string "common/lib/libc/arch/$model/string"; do
            if [ -f "$dir/$file" ]; then source="$dir/$file"; break; fi
        done
        test -n "$source"
        obj="$work/objects$bits/${file%.S}.o"
        compile -c "$source" -o "$obj"
        "${READELF:-readelf}" -h "$obj" > "$work/header"
        grep -Eq "Class:[[:space:]]+ELF$bits" "$work/header"
        grep -Eq "Machine:[[:space:]]+$machine" "$work/header"
        set -- "$@" "$obj"
    done
    "$target_ar" crD "$work/libstring.$bits.a" "$@"
    "$target_ranlib" -D "$work/libstring.$bits.a"
    "$target_ar" t "$work/libstring.$bits.a" > "$work/members"
    test "$(wc -l < "$work/members")" -eq "$#"
    cat > "$work/client.c" <<'CLIENT'
#include <string.h>
#include <strings.h>
#include <unistd.h>
/* Select the actual archive providers with ordinary public prototypes. */
size_t ordinary_strings(char *dst, const char *src, size_t n)
{
    bzero(dst, n);
    bcopy(src, dst, n);
    memcpy(dst, src, n);
    memmove(dst, src, n);
    memset(dst, 0, n);
    strcpy(dst, src);
    strcat(dst, src);
    swab(src, dst, n);
    return strlen(dst) + (size_t)strcmp(dst, src) +
        (size_t)strncmp(dst, src, n) + (size_t)ffs((int)n) +
        (memchr(dst, 0, n) != 0) + (strchr(dst, 'a') != 0) +
        (strrchr(dst, 'a') != 0);
}
char pointer_width[sizeof(void *)];
CLIENT
    compile -std=gnu99 -Wall -Wextra -Werror -O2 -c "$work/client.c" -o "$work/client.$bits.o"
    "$target_ld" -m "$emulation" -r "$work/client.$bits.o" "$work/libstring.$bits.a" -o "$work/linked.$bits.o"
    "${NM:-nm}" -g -P "$work/linked.$bits.o" > "$work/symbols"
    for sym in bcopy bzero ffs memchr memcpy memmove memset strcat strchr strcmp strcpy strlen strncmp strrchr swab; do
        awk -v sym="$sym" '$1==sym && $2=="T" {ok=1} END {exit !ok}' "$work/symbols"
    done
    "${READELF:-readelf}" -sW "$work/linked.$bits.o" > "$work/elf-symbols"
    awk -v width="$width" '$8=="pointer_width" && $3==width && $4=="OBJECT" && $7!="UND" {ok=1} END {exit !ok}' "$work/elf-symbols"
    "${READELF:-readelf}" -h "$work/linked.$bits.o" > "$work/header"
    grep -Eq "Class:[[:space:]]+ELF$bits" "$work/header"
    grep -Eq "Type:[[:space:]]+REL" "$work/header"
    echo "PASS: ELF$bits actual native libc string assembly manifest and archive ($# objects)"
done
