#!/bin/sh
# Compile and execute the real VM wrapper without host libc.
# Requires a Linux x86 host with i386 execution support, GCC and GNU ld.
set -eu
mode=${1:-run}
case "$mode" in run|--compile-only) ;; *) exit 2 ;; esac
cd "$(dirname "$0")/.."
root=$PWD
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
inc=$tmp/headers
vm=$root/minix/servers/vm
mkdir -p "$inc"/machine "$inc"/sys
ln -s "$root/minix/include/minix/ipc_abi/legacy/minix" "$inc/minix"
for p in "$root"/sys/arch/i386/include/* "$root"/minix/include/arch/i386/include/*; do
    ln -sfT "$p" "$inc/machine/${p##*/}"
done
for p in "$root"/sys/sys/* "$root"/minix/include/sys/*; do
    ln -sfT "$p" "$inc/sys/${p##*/}"
done
ln -sfT "$root/sys/arch/x86/include" "$inc/x86"
ln -sfT "$root/minix/include/minix" "$inc/minix"
ln -sfT "$root/sys/uvm" "$inc/uvm"
ln -sfT "$root/sys/dev" "$inc/dev"
gccinc=$(gcc -print-file-name=include)
for src in "$vm"/dma_lease.c "$vm"/dma_lease_vm.c "$root"/releasetools/test_vm_dma_lease_i386.c; do
    gcc -m32 -O2 -std=gnu99 -Wall -Wextra -Werror -ffreestanding \
        -fno-builtin -fno-pie -fno-stack-protector -fcommon \
        -D__minix -D__minix__ -D__NetBSD__ -D_MINIX -D_MINIX_SYSTEM \
        -nostdinc -I"$vm" -I"$vm/arch/i386" -I"$root/minix" \
        -I"$inc" -I"$root/minix/include" -I"$root/include" \
        -I"$root/sys" -I"$gccinc" -c "$src" -o "$tmp/$(basename "$src" .c).o"
done
ld -m elf_i386 -e _start -o "$tmp/fixture" "$tmp"/*.o
if [ "$mode" = run ]; then
    if command -v qemu-i386 >/dev/null 2>&1; then
        qemu-i386 "$tmp/fixture"
    else
        "$tmp/fixture"
    fi
fi
gcc -m32 -std=gnu99 -Wall -Wextra -Werror -fsyntax-only -ffreestanding \
    -fno-builtin -D__minix -D__minix__ -D__NetBSD__ -D_MINIX -D_MINIX_SYSTEM \
    -nostdinc -I"$vm" -I"$vm/arch/i386" -I"$root/minix" \
    -I"$inc" -I"$root/minix/include" -I"$root/include" \
    -I"$root/sys" -I"$gccinc" "$vm"/exit.c "$vm"/rs.c
if [ "$mode" = run ]; then
    echo "i386 actual VM lease wrapper execution and exit/RS syntax passed"
else
    echo "i386 VM lease wrapper compile/link and exit/RS syntax passed (execution not requested)"
fi
