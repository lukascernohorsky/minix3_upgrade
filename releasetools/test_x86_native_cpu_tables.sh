#!/bin/sh
# Compile real GDT/TSS/IDT encoders with the native compiler and run only
# the unprivileged byte/negative tests in the host ABI lane.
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
if [ "$native_archive" = yes ]; then label='actual MINIX Clang'; else label='host-model GCC'; fi
inc="$headers/ELF64"
arch=minix/kernel/arch/x86_64/experimental
for unit in native_cpu_tables native_cpu_tables_test; do
    x86_archive_compile -D__NetBSD__ -D_MINIX -D_MINIX_SYSTEM=1 \
        -nostdinc -I"$inc" -isystem "$builtin" -ffreestanding -fno-builtin \
        -std=gnu99 -Wall -Wextra -Werror -Iminix -Ilib/libc/include \
        -c "$arch/$unit.c" -o "$work/$unit.o"
    "${READELF:-readelf}" -h "$work/$unit.o" > "$work/elf"
    grep -Eq 'Class:[[:space:]]+ELF64' "$work/elf"
    grep -Eq 'Type:[[:space:]]+REL' "$work/elf"
    grep -F 'Advanced Micro Devices X86-64' "$work/elf" >/dev/null
done
"${NM:-nm}" -u "$work/native_cpu_tables.o" > "$work/undef"
# Compiler aggregate copies may call the ordinary kernel memory primitives.
awk 'NF && $NF !~ /^(memcpy|memset)$/ {exit 1}' "$work/undef"
echo "PASS: $label ELF64 actual native GDT/TSS/IDT construction; no table activation"
if [ "$native_archive" = no ]; then
    "${CC:-cc}" -m64 "$work/native_cpu_tables.o" "$work/native_cpu_tables_test.o" -o "$work/client"
    "$work/client"
    echo 'PASS: host-ABI ELF64 exact ring-0/ring-3 GDT, TSS and IDT bytes and invalid-input preservation'
fi
