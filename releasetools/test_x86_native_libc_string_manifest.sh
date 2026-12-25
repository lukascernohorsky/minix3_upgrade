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
    compile -std=gnu99 -Wall -Wextra -Werror -O2 -g -c "$work/client.c" -o "$work/client.$bits.o"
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
    # Final static ELF inspection of the same actual archive, with the
    # in-tree MINIX identification. The entry is an ordinary function,
    # deliberately not a program startup; never execute this file.
    if [ -n "${X86_TARGET_CLANG:-}" ]; then
        sh usr.bin/genassym/genassym.sh -- "$X86_TARGET_CLANG" -target "$triple" \
            -fno-integrated-as -ffreestanding -fno-builtin -nostdinc \
            -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE "-DELFSIZE=$bits" \
            "-I$work/inc$bits" -Iminix/include -Iinclude -Isys -Icommon/include \
            < lib/csu/common/sysident_assym.cf > "$work/inc$bits/sysident_assym.h"
    else
        sh usr.bin/genassym/genassym.sh -- "${CC:-cc}" "-m$bits" \
            -ffreestanding -fno-builtin -nostdinc -D__minix -D__NetBSD__ -D_MINIX \
            -D_NETBSD_SOURCE "-DELFSIZE=$bits" "-I$work/inc$bits" \
            -Iminix/include -Iinclude -Isys -Icommon/include \
            < lib/csu/common/sysident_assym.cf > "$work/inc$bits/sysident_assym.h"
    fi
    compile "-DELFSIZE=$bits" -c lib/csu/common/sysident.S -o "$work/sysident.$bits.o"
    "$target_ld" -m "$emulation" -static --no-undefined -e ordinary_strings \
        "$work/client.$bits.o" "$work/sysident.$bits.o" "$work/libstring.$bits.a" \
        -o "$work/static-probe.$bits.elf"
    "${READELF:-readelf}" -h "$work/static-probe.$bits.elf" > "$work/static-header"
    grep -Eq "Class:[[:space:]]+ELF$bits" "$work/static-header"
    grep -Eq "Machine:[[:space:]]+$machine" "$work/static-header"
    grep -Eq "Type:[[:space:]]+EXEC" "$work/static-header"
    "${READELF:-readelf}" -n "$work/static-probe.$bits.elf" > "$work/static-notes"
    grep -Eq 'Minix[[:space:]]+0x00000004[[:space:]]+NT_VERSION' "$work/static-notes"
    "${NM:-nm}" -u "$work/static-probe.$bits.elf" > "$work/static-undefined"
    test ! -s "$work/static-undefined"
    "${NM:-nm}" -g -P "$work/static-probe.$bits.elf" > "$work/static-symbols"
    for sym in bcopy bzero ffs memchr memcpy memmove memset strcat strchr strcmp strcpy strlen strncmp strrchr swab; do
        awk -v sym="$sym" '$1==sym && $2=="T" {ok=1} END {exit !ok}' "$work/static-symbols"
    done
    entry=$(awk '/Entry point address:/ {sub(/^0x/,"",$NF); sub(/^0+/,"",$NF); print tolower($NF)}' "$work/static-header")
    address=$(awk '$1=="ordinary_strings" && $2=="T" {sub(/^0+/,"",$3); print tolower($3)}' "$work/static-symbols")
    test -n "$entry" && test "$entry" = "$address"
    "${READELF:-readelf}" -lW "$work/static-probe.$bits.elf" > "$work/static-segments"
    grep -Eq '^[[:space:]]*LOAD[[:space:]]' "$work/static-segments"
    if grep -Eq '^[[:space:]]*(INTERP|DYNAMIC)[[:space:]]' "$work/static-segments"; then exit 1; fi
    "${READELF:-readelf}" -dW "$work/static-probe.$bits.elf" > "$work/static-dynamic"
    if grep -q NEEDED "$work/static-dynamic"; then exit 1; fi
    echo "PASS: ELF$bits final static native string archive link and MINIX note (not executed)"
    if [ -n "${X86_LLVM_INSPECT_BIN:-}" ]; then
        bin="$X86_LLVM_INSPECT_BIN"
        original="$work/static-probe.$bits.elf"
        debug="$work/static-probe.$bits.debug"
        stripped="$work/stripped.$bits.elf"
        "$bin/llvm-readobj" --file-headers --sections --symbols --notes "$original" > "$work/llvm-inspect"
        grep -q 'ordinary_strings' "$work/llvm-inspect"
        "$bin/llvm-nm" -u "$original" > "$work/llvm-undefined"
        test ! -s "$work/llvm-undefined"
        "$bin/llvm-objdump" -h "$original" > "$work/llvm-sections"
        grep -q '.note.netbsd.ident' "$work/llvm-sections"
        "$bin/llvm-objcopy" --only-keep-debug "$original" "$debug"
        cp "$original" "$stripped"
        "$bin/llvm-strip" --strip-debug "$stripped"
        "$bin/llvm-objcopy" --add-gnu-debuglink="$debug" "$stripped"
        "${READELF:-readelf}" -SW "$original" > "$work/original-sections"
        "${READELF:-readelf}" -SW "$debug" > "$work/debug-sections"
        "${READELF:-readelf}" -SW "$stripped" > "$work/stripped-sections"
        grep -q '\.debug_info' "$work/original-sections"
        grep -q '\.debug_info' "$work/debug-sections"
        if grep -q '\.debug_info' "$work/stripped-sections"; then exit 1; fi
        grep -q '\.gnu_debuglink' "$work/stripped-sections"
        "${READELF:-readelf}" -p .gnu_debuglink "$stripped" > "$work/stripped-debuglink"
        grep -F "static-probe.$bits.debug" "$work/stripped-debuglink"
        "${READELF:-readelf}" -h "$stripped" > "$work/stripped-header"
        for field in 'Class:' 'Machine:' 'Type:' 'Entry point address:'; do
            original_field=$(grep -F "$field" "$work/static-header")
            stripped_field=$(grep -F "$field" "$work/stripped-header")
            test -n "$original_field"
            test "$original_field" = "$stripped_field"
        done
        "${READELF:-readelf}" -n "$stripped" > "$work/stripped-notes"
        cmp "$work/static-notes" "$work/stripped-notes"
        "${NM:-nm}" -u "$stripped" > "$work/stripped-undefined"
        test ! -s "$work/stripped-undefined"
        for section in .text .note.netbsd.ident; do
            "${READELF:-readelf}" -x "$section" "$original" > "$work/original-hex"
            "${READELF:-readelf}" -x "$section" "$stripped" > "$work/stripped-hex"
            cmp "$work/original-hex" "$work/stripped-hex"
        done
        "${READELF:-readelf}" -lW "$stripped" > "$work/stripped-segments"
        if grep -Eq '^[[:space:]]*(INTERP|DYNAMIC)[[:space:]]' "$work/stripped-segments"; then exit 1; fi
        echo "PASS: ELF$bits LLVM inspection and split debug packaging preserves text, entry and MINIX note"
    fi

done
