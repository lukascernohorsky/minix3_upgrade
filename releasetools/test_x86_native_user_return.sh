#!/bin/sh
# Actual process-frame validation and compile-only privileged primitives.
set -eu
[ "$#" -eq 1 ] || { echo "usage: $0 STAGED_HEADERS" >&2; exit 2; }
headers=$(cd "$1" && pwd -P)
cd "$(dirname "$0")/.."; root=$PWD
. "$root/releasetools/x86-native-archive-tools.sh"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
export LC_ALL=C
x86_archive_mode
x86_archive_check_input "$headers"
bits=64
x86_archive_model
if [ "$native_archive" = yes ]; then
    label='actual MINIX Clang'; disassembler="$binutils/binutils/objdump"
else
    label='host-model GCC'; disassembler="${OBJDUMP:-objdump}"
fi
inc="$headers/ELF64"
arch=minix/kernel/arch/x86_64/experimental
for unit in native_user_return native_user_return_test; do
    x86_archive_compile -D__NetBSD__ -D_MINIX -D_MINIX_SYSTEM=1 \
        -nostdinc -I"$inc" -isystem "$builtin" -ffreestanding -fno-builtin \
        -std=gnu99 -Wall -Wextra -Werror -Iminix -Ilib/libc/include \
        -c "$arch/$unit.c" -o "$work/$unit.o"
    "${READELF:-readelf}" -h "$work/$unit.o" > "$work/elf"
    grep -Eq 'Class:[[:space:]]+ELF64' "$work/elf"
    grep -Eq 'Type:[[:space:]]+REL' "$work/elf"
done
x86_archive_compile -Werror -c "$arch/native_cpu_tables_activate.S" -o "$work/activate.o"
"${READELF:-readelf}" -h "$work/activate.o" > "$work/elf"
grep -Eq 'Class:[[:space:]]+ELF64' "$work/elf"
grep -F 'Advanced Micro Devices X86-64' "$work/elf" >/dev/null
"${NM:-nm}" -u "$work/activate.o" > "$work/undef"; test ! -s "$work/undef"
"$disassembler" -d "$work/activate.o" > "$work/disassembly"
for insn in lgdt lidt ltr sgdt sidt str lret; do
    grep -Eq "[[:space:]]${insn}q?([[:space:]]|$)" "$work/disassembly"
done
echo "PASS: $label ELF64 actual user-return shape and native CPU-table activation/readback instructions; no privileged execution"
if [ "$native_archive" = no ]; then
    # Deliberately do not link the privileged assembly into the host client.
    "${CC:-cc}" -m64 "$work/native_user_return.o" "$work/native_user_return_test.o" -o "$work/client"
    "$work/client"
    echo 'PASS: host-ABI ELF64 actual proc-owned frame, endpoint generation, selector, flags and canonical address checks'
fi
