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
compile() {
    cc -m64 -D__minix -D__NetBSD__ -D_MINIX -D_MINIX_SYSTEM=1 -D__kernel__ \
        -std=gnu99 -ffreestanding -O2 -ffunction-sections -fdata-sections -Werror -fno-stack-protector \
        -fno-builtin -mno-red-zone -mgeneral-regs-only -fno-pie \
        -nostdinc -I"$headers" -isystem "$(cc -print-file-name=include)" \
        -Iminix -I"$arch" -I"$arch/include" -c "$1" -o "$2"
}
# The four pending ABI units remain visible in the unresolved inventory.
calls=$(sed -n '/^\.if/q; s/^[[:space:]]*\(do_[a-z_]*\)\.c.*/system\/\1/p' minix/kernel/system/Makefile.inc)
for unit in main table cpulocals interrupt clock arch/x86_64/pc arch/x86_64/process \
    proc system utility usermapped_data profile system/do_sprofile $calls; do
    case "$unit" in
        system/do_trace|system/do_mcontext|system/do_sigsend|system/do_sigreturn)
            echo "PENDING: $unit"; continue ;;
    esac
    if ! compile "minix/kernel/$unit.c" "$work/${unit##*/}.o"; then
        failed=1
    else
        echo "PASS: AMD64 kernel $unit.o"
    fi
done
test "$failed" = 0
ld -m elf_x86_64 -r "$work"/*.o -o "$work/core.rel"
nm -u "$work/core.rel"
nm --defined-only "$work/core.rel" | grep -E ' T (__k_unpaged_)?kmain$'
compile releasetools/amd64_proc_init.c "$work/test.o"
cc -no-pie -Wl,--gc-sections,--wrap=enqueue "$work/do_exec.o" "$work/test.o" "$work/proc.o" "$work/table.o" "$work/cpulocals.o" "$work/process.o" -o "$work/check"
"$work/check"
echo "PASS: proc_init, slot ownership and 64-bit IPC secondary return and exec registers"
