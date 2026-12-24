#!/bin/sh
# Compile and relocatably link existing user-space startup sources.
# This is not a native guest executable or a profiling implementation.
set -eu
LC_ALL=C
export LC_ALL
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM

check_object()
{
    "${READELF:-readelf}" -h "$1" > "$work/elf.txt"
    grep -Eq "Class:[[:space:]]+ELF$bits" "$work/elf.txt"
    grep -Eq "Machine:[[:space:]]+$machine" "$work/elf.txt"
    grep -Eq "Type:[[:space:]]+REL" "$work/elf.txt"
}

for bits in 32 64; do
    case "$bits" in
      32) model=i386; ldmodel=elf_i386; machine="Intel 80386"; width=4 ;;
      64) model=x86_64; ldmodel=elf_x86_64; machine="Advanced Micro Devices X86-64"; width=8 ;;
    esac
    sh releasetools/prepare_x86_model_headers.sh "$bits" "$work/inc$bits"
    compile()
    {
        "${CC:-cc}" "-m$bits" -ffreestanding -fno-builtin -nostdinc \
            -D__minix -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE "-DELFSIZE=$bits" \
            "-I$work/inc$bits" -Iminix/include -Iinclude -Isys -Icommon/include \
            -Ilib/csu/common "$@"
    }
    compile -c "lib/csu/arch/$model/crt0.S" -o "$work/start.$bits.o"
    compile -O2 -std=gnu99 -Wall -Wextra -Werror -fPIC \
        -c lib/csu/common/crt0-common.c -o "$work/common.$bits.o"
    "${LD:-ld}" -m "$ldmodel" -r "$work/start.$bits.o" "$work/common.$bits.o" \
        -o "$work/crt0.$bits.o"
    for obj in start common crt0; do check_object "$work/$obj.$bits.o"; done
    "${NM:-nm}" -g -P "$work/crt0.$bits.o" > "$work/symbols"
    for symbol in _start __start ___start; do
        awk -v sym="$symbol" '$1==sym && $2=="T" {ok=1} END {exit !ok}' "$work/symbols"
    done
    awk '$1=="_start" {a=$3} $1=="__start" {b=$3} END {exit !(a!="" && a==b)}' "$work/symbols"
    "${READELF:-readelf}" -sW "$work/crt0.$bits.o" > "$work/elf-symbols"
    for symbol in environ __progname __ps_strings; do
        awk -v sym="$symbol" -v width="$width" \
            '$8==sym && $3==width && $4=="OBJECT" && $7!="UND" {ok=1} END {exit !ok}' \
            "$work/elf-symbols"
    done
    # Common startup is resolved by the partial link; libc and executable
    # entry dependencies are deliberately left for the native target link.
    for symbol in main _libc_init _exit exit atexit; do
        awk -v sym="$symbol" '$1==sym && $2=="U" {ok=1} END {exit !ok}' "$work/symbols"
    done
    awk '$1=="___start" && $2=="U" {bad=1} END {exit bad}' "$work/symbols"
    echo "PASS: ELF$bits actual crt0 relocatable link and native-width startup globals"

    # Generate the identification constants using the same in-tree tool
    # and source manifest used by the production CSU Makefile.
    sh usr.bin/genassym/genassym.sh -- "${CC:-cc}" "-m$bits" \
        -ffreestanding -fno-builtin -nostdinc \
        -D__minix -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE "-DELFSIZE=$bits" \
        "-I$work/inc$bits" -Iminix/include -Iinclude -Isys -Icommon/include \
        < lib/csu/common/sysident_assym.cf > "$work/inc$bits/sysident_assym.h"
    test -s "$work/inc$bits/sysident_assym.h"
    for obj in crti crtbegin crtend crtn; do
        compile -c "lib/csu/arch/$model/$obj.S" -o "$work/$obj.$bits.o"
        check_object "$work/$obj.$bits.o"
    done
    compile -DSHARED -fPIC -c "lib/csu/arch/$model/crtbegin.S" \
        -o "$work/crtbeginS.$bits.o"
    check_object "$work/crtbeginS.$bits.o"
    compile -c lib/csu/common/sysident.S -o "$work/sysident.$bits.o"
    check_object "$work/sysident.$bits.o"
    "${READELF:-readelf}" -n "$work/sysident.$bits.o" > "$work/notes"
    grep -Eq 'Minix[[:space:]]+0x00000004[[:space:]]+NT_VERSION' "$work/notes"
    for begin in crtbegin crtbeginS; do
        # The production order places the init/fini prologue before the
        # constructor/destructor object and the epilogue last.
        "${LD:-ld}" -m "$ldmodel" -r "$work/crt0.$bits.o" \
            "$work/crti.$bits.o" "$work/$begin.$bits.o" \
            "$work/crtend.$bits.o" "$work/crtn.$bits.o" \
            -o "$work/csu-$begin.$bits.o"
        check_object "$work/csu-$begin.$bits.o"
        "${READELF:-readelf}" -n "$work/csu-$begin.$bits.o" > "$work/notes"
        grep -Eq 'Minix[[:space:]]+0x00000004[[:space:]]+NT_VERSION' "$work/notes"
        "${NM:-nm}" -g -P "$work/csu-$begin.$bits.o" > "$work/symbols"
        for sym in _init _fini; do
            awk -v sym="$sym" '$1==sym && $2=="T" {ok=1} END {exit !ok}' "$work/symbols"
        done
        awk '$1=="__CTOR_LIST_END__" && $2=="D" {ok=1} END {exit !ok}' "$work/symbols"
        "${READELF:-readelf}" -sW "$work/csu-$begin.$bits.o" > "$work/elf-symbols"
        awk -v width="$width" \
            '$8=="__dso_handle" && $3==width && $4=="OBJECT" && $7!="UND" {ok=1} END {exit !ok}' \
            "$work/elf-symbols"
        awk '$2=="U" && ($1=="_init" || $1=="_fini" || $1=="___start" || $1=="__CTOR_LIST_END__") {bad=1} END {exit bad}' "$work/symbols"
        echo "PASS: ELF$bits full ordinary CSU object set ($begin) partial link and MINIX ELF note"
    done
    if [ "$bits" = 32 ]; then
        compile -O2 -std=gnu99 -Wall -Wextra -Werror -fPIC -DMCRT0 \
            -c lib/csu/common/crt0-common.c -o "$work/gcrt0-common.32.o"
        "${LD:-ld}" -m "$ldmodel" -r "$work/start.32.o" "$work/gcrt0-common.32.o" \
            -o "$work/gcrt0.32.o"
        check_object "$work/gcrt0.32.o"
        "${NM:-nm}" -u -P "$work/gcrt0.32.o" > "$work/profile-imports"
        for symbol in monstartup _mcleanup; do
            awk -v sym="$symbol" '$1==sym && $2=="U" {ok=1} END {exit !ok}' "$work/profile-imports"
        done
        echo "PASS: ELF32 existing profiling startup object preserved"
    fi
done
echo "AMD64 profiling startup and complete guest executable link are not qualified."
