#!/bin/sh
# CPU-only VirtIO memory configuration fixture; no guest memory or device actions.
set -eu
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
trap 'exit 1' HUP INT TERM
lib=minix/lib/libvirtio
cat > "$tmp/test.c" <<'C'
#include <assert.h>
#include <stdio.h>
#include <string.h>
#include "virtio_mem_core.h"

static void wire(uint8_t *p, uint64_t value, size_t n)
{
	for (size_t i = 0; i < n; i++) {
		p[i] = (uint8_t)value;
		value >>= 8;
	}
}

int main(void)
{
	struct virtio_mem_config_metadata config;
	uint8_t frame[VIRTIO_MEM_CONFIG_BYTES] = {0};

	/* Ordinary metadata for larger regions, even when decoded on
	 * i386. This is not storage or a process address to dereference.
	 */
	wire(frame, UINT64_C(0x200000), 8);
	wire(frame + 8, 2, 2);
	wire(frame + 16, UINT64_C(0x100000000), 8);
	wire(frame + 24, UINT64_C(0x400000000), 8);
	wire(frame + 32, UINT64_C(0x200000000), 8);
	wire(frame + 40, UINT64_C(0x80000000), 8);
	wire(frame + 48, UINT64_C(0x100000000), 8);
	assert(virtio_mem_config_decode(frame, sizeof(frame), 1, &config) == 0 &&
	    config.block_size == UINT64_C(0x200000) &&
	    config.region_addr == UINT64_C(0x100000000) &&
	    config.region_size == UINT64_C(0x400000000) &&
	    config.usable_size == UINT64_C(0x200000000) &&
	    config.plugged_size == UINT64_C(0x80000000) &&
	    config.requested_size == UINT64_C(0x100000000) &&
	    config.region_blocks == 8192 && config.usable_blocks == 4096 &&
	    config.plugged_blocks == 1024 && config.requested_blocks == 2048 &&
	    config.node_valid && config.node_id == 2);

	/* The next coherent report may contain a lower requested size.
	 * No operation or authority is inferred from this difference.
	 */
	wire(frame + 48, UINT64_C(0x40000000), 8);
	assert(virtio_mem_config_decode(frame, sizeof(frame), 0, &config) == 0 &&
	    config.requested_blocks == 512 && config.plugged_blocks == 1024 &&
	    !config.node_valid && config.node_id == 0);

	/* A passive report can have no currently usable or plugged region. */
	wire(frame + 32, 0, 8);
	wire(frame + 40, 0, 8);
	wire(frame + 48, 0, 8);
	assert(virtio_mem_config_decode(frame, sizeof(frame), 0, &config) == 0 &&
	    config.region_blocks == 8192 && config.usable_blocks == 0 &&
	    config.plugged_blocks == 0 && config.requested_blocks == 0);
	puts("VirtIO memory CPU-only config and 64-bit unit fixtures passed");
	return 0;
}
C
"${CC:-cc}" -std=c99 -Wall -Wextra -Werror -pedantic -fsanitize=undefined \
    -fno-sanitize-recover=all -I"$lib" "$tmp/test.c" \
    "$lib/virtio_mem_core.c" -o "$tmp/test"
"$tmp/test"
mkdir "$tmp/machine"
for dir in sys/arch/i386/include minix/include/arch/i386/include; do
    for header in "$PWD/$dir/"*; do
        ln -sf "$header" "$tmp/machine/${header##*/}"
    done
done
ln -s "$PWD/sys/arch/i386/include" "$tmp/i386"
ln -s "$PWD/sys/arch/x86/include" "$tmp/x86"
ln -s "$PWD/sys/sys/stdint.h" "$tmp/stdint.h"
"${CC:-cc}" -m32 -std=gnu99 -ffreestanding -fno-builtin \
    -D__minix -D__NetBSD__ -D_MINIX -D_MINIX_SYSTEM=1 \
    -I"$tmp" -Iminix/include -Iinclude -Isys -I"$lib" \
    -Wall -Wextra -Wstrict-prototypes -Wmissing-prototypes -Wshadow -Werror \
    -c "$lib/virtio_mem_core.c" -o "$tmp/mem32.o"
LC_ALL=C "${READELF:-readelf}" -h "$tmp/mem32.o" | grep -Eq 'Class:[[:space:]]+ELF32'
echo 'VirtIO memory production core ELF32 compile passed'
