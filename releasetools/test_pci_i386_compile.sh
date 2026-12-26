#!/bin/sh
# Compile the production PCI service against its i386 target headers before
# the lengthy release build. In particular, keep the target -Wshadow check.
set -eu
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
trap 'exit 1' HUP INT TERM
mkdir "$tmp/machine"
for dir in sys/arch/i386/include minix/include/arch/i386/include; do
    for header in "$PWD/$dir/"*; do
        ln -sf "$header" "$tmp/machine/${header##*/}"
    done
done
ln -s "$PWD/sys/arch/i386/include" "$tmp/i386"
ln -s "$PWD/sys/arch/x86/include" "$tmp/x86"
ln -s "$PWD/minix/include/minix/ipc_abi/legacy/minix" "$tmp/minix"
ln -s "$PWD/sys/sys/stdint.h" "$tmp/stdint.h"
for mode in up smp; do
    set --
    if [ "$mode" = smp ]; then
        set -- -DCONFIG_SMP -DCONFIG_MAX_CPUS=8
    fi
    "${CC:-cc}" -m32 -std=gnu99 -fno-builtin -ffreestanding -fsyntax-only \
        -D__minix -D__NetBSD__ -D_MINIX -D_MINIX_SYSTEM=1 "$@" \
        -I"$tmp" -Iminix/include -Iinclude -Isys -Iminix -Ilib/libpci \
        -Wall -Wstrict-prototypes -Wmissing-prototypes -Wpointer-arith \
        -Wreturn-type -Wswitch -Wshadow -Wcast-qual -Wwrite-strings \
        -Wextra -Wno-unused-parameter -Wno-sign-compare -Wno-pointer-sign \
        -Wno-unused -Werror \
        minix/drivers/bus/pci/pci.c minix/drivers/bus/pci/main.c
    echo "Production PCI i386 $mode compile passed"
done
