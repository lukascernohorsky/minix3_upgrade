#!/bin/sh
# Host build of the actual portable L1E control-plane implementation.
set -eu
root=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT HUP INT TERM
src="$root/minix/drivers/net/ale_probe"
case "${ALE_UBSAN:-0}" in
    0) set -- ;;
    1) set -- -fsanitize=undefined -fno-sanitize-recover=all ;;
    *) echo "ALE_UBSAN must be 0 or 1" >&2; exit 1 ;;
esac
"${CC:-cc}" "$@" -std=c99 -Wall -Wextra -Werror -pedantic -I "$src" \
    "$src/ale_core.c" "$src/ale_queue.c" "$root/releasetools/test_ale_probe.c" -o "$tmp/probe"
"$tmp/probe"
awk '/^cleanup\(void\)$/ { active=1; print "static int" }
    active {print} active && /^}/ {done=1; exit}
    END {if(!done)exit 1}' "$src/ale_probe.c" > "$tmp/ale-cleanup.inc"
awk '$1 == "#define" && $2 ~ /^(PCI_CR|PCI_CR_MAST_EN|PCI_CR_MEM_EN|PCI_INTX_DISABLE)$/ {print $1, $2, $3}' \
    "$root/minix/include/arch/i386/include/pci.h" "$src/ale_probe.c" > "$tmp/ale-pci-registers.inc"
"${CC:-cc}" "$@" -std=c99 -Wall -Wextra -Werror -pedantic -I "$src" -I "$tmp" \
    "$root/releasetools/test_ale_pci_cleanup.c" -o "$tmp/cleanup"
"$tmp/cleanup"

"${CC:-cc}" "$@" -std=c99 -Wall -Wextra -Werror -pedantic -I "$src" \
    "$src/ale_queue.c" "$src/ale_tx_wire.c" "$root/releasetools/test_ale_tx_wire.c" -o "$tmp/tx-wire"
"$tmp/tx-wire"

"${CC:-cc}" "$@" -std=c99 -Wall -Wextra -Werror -pedantic -I "$src" \
    "$src/ale_queue.c" "$src/ale_rx_wire.c" "$root/releasetools/test_ale_rx_wire.c" -o "$tmp/rx-wire"
"$tmp/rx-wire"

"${CC:-cc}" "$@" -std=c99 -Wall -Wextra -Werror -pedantic -I "$src" \
    "$src/ale_core.c" "$src/ale_queue.c" "$src/ale_tx_wire.c" "$src/ale_rx_wire.c" \
    "$src/ale_dma_plan.c" "$root/releasetools/test_ale_dma_plan.c" -o "$tmp/dma-plan"
"$tmp/dma-plan"

"${CC:-cc}" "$@" -std=c99 -Wall -Wextra -Werror -pedantic -I "$src" \
    "$src/ale_core.c" "$src/ale_queue.c" "$src/ale_tx_wire.c" "$src/ale_rx_wire.c" \
    "$src/ale_dma_plan.c" "$src/ale_dma_prepare.c" "$root/releasetools/test_ale_dma_prepare.c" -o "$tmp/dma-prepare"
"$tmp/dma-prepare"
"${CC:-cc}" "$@" -std=c99 -Wall -Wextra -Werror -pedantic -I "$src" \
    "$src/ale_core.c" "$src/ale_queue.c" "$src/ale_tx_wire.c" "$src/ale_rx_wire.c" "$src/ale_dma_plan.c" "$src/ale_dma_backing.c" "$root/releasetools/test_ale_dma_backing.c" -o "$tmp/dma-backing"
"$tmp/dma-backing"

# Opt-in actual MINIX i386 build against source headers, not a Linux
# emulation of the service. No real device, runtime or full link is claimed.
case "${ALE_TARGET_COMPILE:-0}" in
    0) exit 0 ;;
    1) ;;
    *) echo "ALE_TARGET_COMPILE must be 0 or 1" >&2; exit 1 ;;
esac
mkdir "$tmp/machine"
for dir in sys/arch/i386/include minix/include/arch/i386/include; do
    for header in "$root/$dir/"*; do ln -sf "$header" "$tmp/machine/${header##*/}"; done
done
ln -s "$root/sys/arch/i386/include" "$tmp/i386"
ln -s "$root/sys/arch/x86/include" "$tmp/x86"
ln -s "$root/sys/sys/stdint.h" "$tmp/stdint.h"
for mode in UP SMP; do
    modeflags=''; [ "$mode" = UP ] || modeflags='-DCONFIG_SMP -DCONFIG_MAX_CPUS=8'
    for unit in ale_probe ale_core ale_queue ale_tx_wire ale_rx_wire ale_dma_plan ale_dma_prepare ale_dma_backing; do
        "${CC:-cc}" -m32 -std=gnu99 -O2 -fno-builtin -ffreestanding -fno-pie -fno-pic \
            -D__minix -D__NetBSD__ -D_MINIX -D_MINIX_SYSTEM=1 -DMINIX_EXPECTED_IPC_PAYLOAD=56 $modeflags \
            -I"$tmp" -I"$root/minix/include/minix/ipc_abi/legacy" -I"$root/minix/include" -I"$root/include" -I"$root/sys" -I"$root/minix" \
            -Wall -Wstrict-prototypes -Wmissing-prototypes -Wpointer-arith -Wreturn-type \
            -Wswitch -Wshadow -Wcast-qual -Wwrite-strings -Wextra -Wno-unused-parameter \
            -Wno-sign-compare -Wno-pointer-sign -Wno-unused -Werror \
            -c "$src/$unit.c" -o "$tmp/$mode-$unit.o"
        readelf -h "$tmp/$mode-$unit.o" > "$tmp/elf"
        grep -q 'Class:.*ELF32' "$tmp/elf"
        grep -q 'Machine:.*Intel 80386' "$tmp/elf"
    done
    ld -m elf_i386 -r "$tmp/$mode-ale_probe.o" "$tmp/$mode-ale_core.o" \
        "$tmp/$mode-ale_queue.o" "$tmp/$mode-ale_tx_wire.o" "$tmp/$mode-ale_rx_wire.o" "$tmp/$mode-ale_dma_plan.o" "$tmp/$mode-ale_dma_prepare.o" "$tmp/$mode-ale_dma_backing.o" -o "$tmp/$mode-driver.o"
    nm -u "$tmp/$mode-driver.o" > "$tmp/imports"
    if grep -q '[[:space:]]ale_' "$tmp/imports"; then
        echo "Unresolved ALE driver symbols" >&2; exit 1
    fi
    echo "ALE actual i386 $mode objects: ELF32 and internal partial link passed"
done
