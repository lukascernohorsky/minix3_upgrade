#!/bin/sh
# Actual entry points with an in-memory disk, never host devices or DMA.
# Host fixture is not a native MINIX executable. Real ELF32 compile/link
# is independent, and execution of that fixture is optional on IA32 hosts.
set -eu
export LC_ALL=C
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
trap 'exit 1' HUP INT TERM
mkdir -p "$tmp/host/minix" "$tmp/host/sys"
for h in drivers blockdriver_mt drvlib virtio sysutil; do
    ln -s "$PWD/releasetools/virtio-blk-fixture/host.h" "$tmp/host/minix/$h.h"
done
ln -s "$PWD/releasetools/virtio-blk-fixture/host.h" "$tmp/host/sys/ioc_disk.h"
san=
case ${VIRTIO_BLK_UBSAN:-0} in
0) ;;
1) san='-fsanitize=undefined -fno-sanitize-recover=all';;
*) exit 2;;
esac
# SELF transfers use the 32-bit MINIX grant field; place this fixture's
# static buffers at ordinary low addresses, not a widened mock grant.
"${CC:-cc}" -std=gnu99 -fno-builtin -fno-pie -no-pie -ffunction-sections \
    -fdata-sections -Wl,--gc-sections $san -DVIRTIO_BLK_HOST_FIXTURE \
    -I"$tmp/host" releasetools/test_virtio_blk_transfer.c -o "$tmp/host-test"
"$tmp/host-test"
echo 'PASS: actual virtio-blk entry points, memory disk read/write/EOF/flush, exact physical spans and final-close status (host fixture)'
sh releasetools/test_virtio_blk_open.sh

mkdir -p "$tmp/machine"
for dir in sys/arch/i386/include minix/include/arch/i386/include; do
    for header in "$PWD/$dir/"*; do
        ln -sf "$header" "$tmp/machine/${header##*/}"
    done
done
ln -s "$PWD/sys/arch/i386/include" "$tmp/i386"
ln -s "$PWD/sys/arch/x86/include" "$tmp/x86"
ln -s "$PWD/minix/include/minix/ipc_abi/legacy/minix" "$tmp/minix"
ln -s "$PWD/sys/sys/stdint.h" "$tmp/stdint.h"
compile()
{
    "${CC:-cc}" -m32 -std=gnu99 -fno-builtin -ffreestanding -fno-pie \
        -ffunction-sections -fdata-sections -D__minix -D__NetBSD__ \
        -D_MINIX -D_MINIX_SYSTEM=1 -I"$tmp" -Iminix/include -Iinclude -Isys -Iminix "$@"
}
for mode in UP SMP; do
    flags=
    [ "$mode" != SMP ] || flags='-DCONFIG_SMP -DCONFIG_MAX_CPUS=8'
    compile $flags -c minix/drivers/storage/virtio_blk/virtio_blk.c -o "$tmp/driver-$mode.o"
    "${READELF:-readelf}" -h "$tmp/driver-$mode.o" > "$tmp/header"
    grep -Eq 'Class:[[:space:]]+ELF32' "$tmp/header"
    grep -Eq 'Machine:[[:space:]]+Intel 80386' "$tmp/header"
    compile $flags -c releasetools/test_virtio_blk_transfer.c -o "$tmp/fixture-$mode.o"
    "${LD:-ld}" -m elf_i386 --gc-sections -e _start -o "$tmp/fixture-$mode" "$tmp/fixture-$mode.o"
    "${READELF:-readelf}" -h "$tmp/fixture-$mode" > "$tmp/header"
    grep -Eq 'Class:[[:space:]]+ELF32' "$tmp/header"
    grep -Eq 'Machine:[[:space:]]+Intel 80386' "$tmp/header"
    echo "PASS: actual driver ELF32 compile and freestanding fixture link ($mode)"
    if [ "${VIRTIO_BLK_RUN_ELF32:-0}" = 1 ]; then
        if [ -n "${VIRTIO_BLK_RUNNER:-}" ]; then
            "$VIRTIO_BLK_RUNNER" "$tmp/fixture-$mode"
        else
            "$tmp/fixture-$mode"
        fi
        echo "PASS: actual ELF32 memory disk fixture execution ($mode)"
    fi
done
