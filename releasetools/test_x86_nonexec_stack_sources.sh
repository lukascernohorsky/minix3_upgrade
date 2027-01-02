#!/bin/sh
# Validate the actual x86 assembler inputs, not a linker flag hiding a note.
set -eu
[ "$#" -eq 1 ] || { echo "usage: $0 STAGED_HEADERS" >&2; exit 2; }
sdk=$(cd "$1" && pwd)
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
export LC_ALL=C
check_note()
{
    "${READELF:-readelf}" -SW "$1" > "$work/sections"
    # The note must be unique, zero-sized and have no allocation/write/execute flags.
    awk '{for(i=1;i<=NF;i++) if($i==".note.GNU-stack") {
        n++; if($(i+1)!="PROGBITS" || $(i+4)!="000000" || NF!=i+8) bad=1
    }} END{exit n!=1 || bad}' "$work/sections"
}
for bits in 32 64; do
    case "$bits" in 32) arch=i386; machine=i386; fmt=elf32-i386; emu=elf_i386;;
        64) arch=x86_64; machine=i386:x86-64; fmt=elf64-x86-64; emu=elf_x86_64;; esac
    n=0
    # POSIX sh does not expand brace lists.
    set --
    for name in bcopy bzero ffs memchr memcmp memcpy memmove memset strcat strchr strcmp strcpy strlen strncmp strrchr swab; do
        [ "$bits:$name" != 64:bzero ] || continue
        for dir in lib/libc/arch/$arch/string lib/libc/string common/lib/libc/arch/$arch/string; do
            if [ -f "$dir/$name.S" ]; then set -- "$@" "$dir/$name.S"; break; fi
        done
    done
    sh usr.bin/genassym/genassym.sh -- "${CC:-cc}" -m"$bits" \
        -D__NetBSD__ -D__minix -D_MINIX -D_NETBSD_SOURCE -DELFSIZE="$bits" \
        -nostdinc -I"$sdk/ELF$bits" -isystem "$("${CC:-cc}" -print-file-name=include)" \
        < lib/csu/common/sysident_assym.cf > "$work/sysident_assym.h"
    test -s "$work/sysident_assym.h"
    set -- "$@" lib/csu/common/sysident.S
    set -- "$@" common/lib/libc/arch/$arch/atomic/atomic.S
    for name in flt_rounds alloca _setjmp; do set -- "$@" lib/libc/arch/$arch/gen/$name.S; done
    case "$bits" in
        32) set -- "$@" lib/libc/arch/i386/gen/setjmp.S lib/libc/arch/i386/gen/sigsetjmp.S common/lib/libc/arch/i386/string/small/memcmp.S;;
        64) set -- "$@" lib/libc/arch/x86_64/gen/__setjmp14.S lib/libc/arch/x86_64/gen/__sigsetjmp14.S;;
    esac
    set -- "$@" lib/libm/arch/i387/s_floor.S
    for name in crt0 crtbegin crti crtn crtend; do set -- "$@" lib/csu/arch/$arch/$name.S; done
    for source do
        obj="$work/$(basename "$source" .S).o"
        "${CC:-cc}" -m"$bits" -D__minix -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE -D_LIBC \
            -nostdinc -I"$sdk/ELF$bits" -isystem "$("${CC:-cc}" -print-file-name=include)" \
            -Icommon/lib/libc/atomic -Icommon/lib/libc/arch/$arch/string -Ilib/libc/include -Ilib/csu/arch/$arch \
            -Ilib/csu/common -I"$work" -ffreestanding -fno-pie -fno-pic -Werror -c "$source" -o "$obj"
        check_note "$obj" || { echo "Invalid stack note: $source" >&2; exit 1; }
        n=$((n+1))
    done
    printf 'RAM disk sample\n' > "$work/imgrd.mfs"
    (cd "$work" && "${OBJCOPY:-objcopy}" -I binary -B "$machine" -O "$fmt" imgrd.mfs imgrd.o &&
        "${OBJCOPY:-objcopy}" --add-section .note.GNU-stack=/dev/null --set-section-flags .note.GNU-stack=readonly imgrd.o)
    check_note "$work/imgrd.o"
    "${OBJCOPY:-objcopy}" -O binary -j .data "$work/imgrd.o" "$work/imgrd.readback"
    cmp "$work/imgrd.mfs" "$work/imgrd.readback"
    # GNU ld defaults to an executable stack if an input is missing a note.
    # Check the effective linked policy without passing -z noexecstack.
    "${LD:-ld}" -m "$emu" --fatal-warnings -e 0 "$work/imgrd.o" "$work/strcmp.o" -o "$work/check.elf"
    "${READELF:-readelf}" -lW "$work/check.elf" > "$work/phdr"
    awk '$1=="GNU_STACK" {n++; flags=""; for(i=7;i<NF;i++) flags=flags $i; if(flags!="RW") bad=1} END{exit n!=1 || bad}' "$work/phdr"
    echo "PASS: ELF$bits $n production assembly stack notes, exact RAM disk bytes and default RW/NX linker stack"
done
