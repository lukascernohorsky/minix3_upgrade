#!/bin/sh
# Compile the portable imported driver cores using the actual target
# headers for each x86 data model. This does not start a device or
# qualify DMA, IPC, a full target build, or hardware operation.
set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
for spec in '32 i386 i386' '64 amd64 x86_64'; do
    set -- $spec
    bits=$1
    inc="$work/include$bits"
    mkdir -p "$inc/machine"
    for dir in sys/arch/"$2"/include minix/include/arch/"$3"/include; do
        for header in "$PWD/$dir/"*; do
            ln -sf "$header" "$inc/machine/${header##*/}"
        done
    done
    ln -s "$PWD/sys/arch/x86/include" "$inc/x86"
    if [ "$bits" = 32 ]; then
        ln -s "$PWD/sys/arch/i386/include" "$inc/i386"
    fi
    ln -s "$PWD/sys/sys/stdint.h" "$inc/stdint.h"
    for src in minix/lib/libvirtio/virtio_rng_core.c \
        minix/lib/libvirtio/virtio_console_core.c \
        minix/drivers/net/ale_probe/ale_core.c \
        minix/drivers/usb/usb2hcd/device_descriptor.c \
        minix/drivers/usb/usb2hcd/configuration_descriptor.c \
        minix/drivers/usb/usb2hcd/hid_boot.c \
        minix/drivers/usb/usb2hcd/mass_storage.c; do
        obj="$work/$bits-${src##*/}.o"
        "${CC:-cc}" -m"$bits" -std=gnu99 -ffreestanding -fno-builtin \
            -D__minix -D__NetBSD__ -D_MINIX -D_MINIX_SYSTEM=1 \
            -I"$inc" -Iminix/include -Iinclude -Isys \
            -Wall -Wextra -Wstrict-prototypes -Wmissing-prototypes \
            -Wshadow -Wcast-qual -Werror -c "$src" -o "$obj"
        LC_ALL=C "${READELF:-readelf}" -h "$obj" | grep -Eq "Class:[[:space:]]+ELF$bits"
        echo "ELF$bits stable driver core compiled: $src"
    done
done
