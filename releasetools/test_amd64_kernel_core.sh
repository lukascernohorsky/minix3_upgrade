#!/bin/sh
# Compile real kernel units against installed native headers. Retain the
# unresolved inventory so object success cannot be mistaken for a boot.
set -eu
headers=$(cd "$1/ELF64" && pwd)
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
arch=minix/kernel/arch/x86_64
failed=0
for unit in main table cpulocals interrupt clock; do
    if ! cc -m64 -D__minix -D__NetBSD__ -D_MINIX -D_MINIX_SYSTEM=1 -D__kernel__ \
        -std=gnu99 -ffreestanding -O2 -Werror -fno-stack-protector \
        -fno-builtin -mno-red-zone -mgeneral-regs-only -fno-pie \
        -nostdinc -I"$headers" -isystem "$(cc -print-file-name=include)" \
        -Iminix -I"$arch" -I"$arch/include" -c "minix/kernel/$unit.c" -o "$work/$unit.o"; then
        failed=1
    else
        echo "PASS: AMD64 kernel $unit.o"
    fi
done
test "$failed" = 0
ld -m elf_x86_64 -r "$work"/*.o -o "$work/core.rel"
nm -u "$work/core.rel"
nm --defined-only "$work/core.rel" | grep -E ' T (__k_unpaged_)?kmain$'
