#!/bin/sh
# Compile the same pure VirtIO core sources for i386 and host x86-64.
# A host ELF64 object does not establish a native MINIX amd64 service.
set -eu
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
trap 'exit 1' HUP INT TERM
lib=minix/lib/libvirtio

mkdir "$tmp/machine"
for dir in sys/arch/i386/include minix/include/arch/i386/include; do
    for header in "$PWD/$dir/"*; do
        ln -sf "$header" "$tmp/machine/${header##*/}"
    done
done
ln -s "$PWD/sys/arch/i386/include" "$tmp/i386"
ln -s "$PWD/sys/arch/x86/include" "$tmp/x86"
ln -s "$PWD/sys/sys/stdint.h" "$tmp/stdint.h"

for source in "$lib"/virtio_*_core.c; do
    name=${source##*/}
    # The i386 object uses actual MINIX target headers.
    "${CC:-cc}" -m32 -std=gnu99 -ffreestanding -fno-builtin \
        -D__minix -D__NetBSD__ -D_MINIX -D_MINIX_SYSTEM=1 \
        -I"$tmp" -Iminix/include -Iinclude -Isys -I"$lib" \
        -Wall -Wextra -Wstrict-prototypes -Wmissing-prototypes \
        -Wshadow -Werror -c "$source" -o "$tmp/$name.32.o"
    LC_ALL=C "${READELF:-readelf}" -h "$tmp/$name.32.o" |
        grep -Eq 'Class:[[:space:]]+ELF32'

    # This proves that the same source compiles on a host LP64 data model,
    # without pretending the separate MINIX amd64 header port is in i386.
    "${CC:-cc}" -m64 -std=c99 -ffreestanding -fno-builtin \
        -I"$lib" -Wall -Wextra -Wstrict-prototypes -Wmissing-prototypes \
        -Wshadow -Werror -pedantic -c "$source" -o "$tmp/$name.64.o"
    LC_ALL=C "${READELF:-readelf}" -h "$tmp/$name.64.o" |
        grep -Eq 'Class:[[:space:]]+ELF64'
    echo "$name: MINIX i386 ELF32 + host x86-64 ELF64"
done
