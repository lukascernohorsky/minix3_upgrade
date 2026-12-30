#!/bin/sh
# Test actual admission predicate using the real target types; no hardware.
set -eu
cd "$(dirname "$0")/.."
root=$PWD; tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
trap 'exit 1' HUP INT TERM
for model in 'i386 32 legacy i386' 'amd64 64 amd64-56 x86_64' 'amd64 64 amd64-120 x86_64'; do
    set -- $model; arch=$1; bits=$2; profile=$3; mach=$4
    sdk="$tmp/$profile"; mkdir -p "$sdk/machine"
    for dir in "sys/arch/$arch/include" "minix/include/arch/$mach/include"; do
        for h in "$root/$dir/"*; do ln -sf "$h" "$sdk/machine/${h##*/}"; done
    done
    ln -s "$root/sys/arch/$arch/include" "$sdk/$arch"
    ln -s "$root/sys/arch/x86/include" "$sdk/x86"
    ln -s "$root/sys/sys/stdint.h" "$sdk/stdint.h"
    ln -s "$root/minix/include/minix/ipc_abi/$profile/minix" "$sdk/minix"
    for mode in UP SMP; do
        flags=; [ "$mode" != SMP ] || flags='-DCONFIG_SMP -DCONFIG_MAX_CPUS=8'
        "${CC:-cc}" -m"$bits" -std=gnu99 -Werror -fno-builtin -ffreestanding \
            -fno-pie -fno-stack-protector -O2 -D__minix -D__NetBSD__ -D_MINIX -D_MINIX_SYSTEM=1 $flags \
            -I"$sdk" -Iminix/include -Iinclude -Isys -Iminix -Iminix/drivers/bus/pci \
            -c releasetools/test_pci_acl_stage.c -o "$sdk/$mode.o"
        emu=elf_i386; [ "$bits" = 32 ] || emu=elf_x86_64
        ld -m "$emu" -e _start -o "$sdk/$mode" "$sdk/$mode.o"
        readelf -h "$sdk/$mode" > "$sdk/elf"
        grep -Eq "Class:[[:space:]]+ELF$bits" "$sdk/elf"
        if [ "$bits" = 64 ]; then
            "$sdk/$mode"
            echo "PASS: PCI ACL stage ordinary records and unique slot policy ELF64 $profile $mode (host fixture)"
        else
            echo "PASS: PCI ACL stage ELF32 $profile $mode compile and link (no native execution)"
        fi
    done
done
