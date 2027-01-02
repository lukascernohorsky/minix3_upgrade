#!/bin/sh
# Ordinary in-memory disk and command-order model; no MMIO or real disk.
set -eu
root=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
src="$root/minix/drivers/storage/ahci"
# Retain the real driver's protocol constants and FIS type. The sole
# header overlay replaces the kernel include with the local model types.
sed '/^#include <minix\/drivers.h>/d' "$src/ahci.h" > "$work/ahci_model.h"
for name in ata_transfer gen_flush_wcache sum_iovec setup_prdt port_transfer port_find_cmd; do
    awk -v name="$name" '$0 ~ "^static [[:alpha:]_]+ " name "\\(" {on=1} on {print} on && /^}/ {exit}' \
        "$src/ahci.c" > "$work/$name.inc"
    test -s "$work/$name.inc"
done
# The callback has a forward declaration, so select its definition.
awk '/^static ssize_t ahci_transfer\(/ {if (++seen==2) on=1} on{print} on && /^}/ {exit}' \
    "$src/ahci.c" > "$work/ahci_transfer.inc"
awk '/^static int is_parallel_transfer_req\(/ {on=1} on{print} on && /^}/ {exit}' \
    "$root/minix/lib/libblockdriver/driver_mt.c" > "$work/is_parallel_transfer_req.inc"
# Exact protocol values; only the message record in the host model is local.
awk '/^#define BDEV_RQ_BASE[[:space:]]/ || /^#define BDEV_(READ|WRITE|GATHER|SCATTER|OPEN|CLOSE|IOCTL)[[:space:]]/ || /^#[[:space:]]+define BDEV_(NOFLAGS|FORCEWRITE)[[:space:]]/ {print}' \
    "$root/minix/include/minix/com.h" > "$work/block_protocol.h"
for mode in normal ubsan; do
    sanitize=
    if [ "$mode" = ubsan ]; then sanitize='-fsanitize=undefined -fno-sanitize-recover=all'; fi
    "${CC:-cc}" -std=c99 -O1 -Wall -Wextra -Werror -Wno-unused-parameter $sanitize \
        -I"$src" -I"$work" "$root/releasetools/test_ahci_forcewrite.c" -o "$work/check"
    "$work/check"
    echo "PASS: actual AHCI callback and blockdriver barrier ($mode)"
done
# Also compile the complete real driver and MT dispatcher as target ELF32
# objects. No multilib runtime or real device is required. The optional
# staged SDK must be the same i386 revision as the checked source tree.
if [ -n "${AHCI_TARGET_HEADERS:-}" ]; then
    inc=$(CDPATH= cd -- "$AHCI_TARGET_HEADERS" && pwd)
else
    inc="$work/target"
    mkdir -p "$inc/machine"
    for dir in "$root/sys/arch/i386/include" "$root/minix/include/arch/i386/include"; do
        for header in "$dir"/*; do ln -sf "$header" "$inc/machine/${header##*/}"; done
    done
    ln -s "$root/sys/arch/i386/include" "$inc/i386"
    ln -s "$root/sys/arch/x86/include" "$inc/x86"
    ln -s "$root/minix/include/minix/ipc_abi/legacy/minix" "$inc/minix"
    ln -s "$root/sys/sys/stdint.h" "$inc/stdint.h"
fi
for mode in UP SMP; do
    flags=
    [ "$mode" = UP ] || flags='-DCONFIG_SMP -DCONFIG_MAX_CPUS=8'
    for source in minix/drivers/storage/ahci/ahci.c minix/lib/libblockdriver/driver_mt.c; do
        obj="$work/${source##*/}-$mode.o"
        "${CC:-cc}" -m32 -D__NetBSD__ -D__minix -D_MINIX -D_MINIX_SYSTEM=1 \
            -D_SYSTEM=1 -DMINIX_EXPECTED_IPC_PAYLOAD=56 -nostdinc -I"$inc" \
            -isystem "$("${CC:-cc}" -print-file-name=include)" \
            -I"$root/minix/include" -I"$root/include" -I"$root/sys" -I"$root/minix" \
            -fno-builtin -fno-common -fno-pie -fno-pic -fno-stack-protector \
            -std=gnu99 -Wformat -Werror -O2 $flags -c "$root/$source" -o "$obj"
        LC_ALL=C "${READELF:-readelf}" -h "$obj" > "$work/object-header"
        grep -Eq 'Class:[[:space:]]+ELF32' "$work/object-header"
        grep -Eq 'Machine:[[:space:]]+Intel 80386' "$work/object-header"
    done
    echo "PASS: actual AHCI and blockdriver MT ELF32 objects ($mode; no native execution)"
done
