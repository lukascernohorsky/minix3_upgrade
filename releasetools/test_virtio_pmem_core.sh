#!/bin/sh
# CPU-only VirtIO persistent-memory configuration fixture; no guest memory or device actions.
set -eu
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
trap 'exit 1' HUP INT TERM
lib=minix/lib/libvirtio
cat > "$tmp/test.c" <<'C'
#include <assert.h>
#include <errno.h>
#include <stdio.h>
#include "virtio_pmem_core.h"

static void
wire(uint8_t *p, uint64_t value)
{
	for (size_t i = 0; i < 8; i++) {
		p[i] = (uint8_t)value;
		value >>= 8;
	}
}

int main(void)
{
	struct virtio_pmem_config_metadata config;
	uint8_t frame[VIRTIO_PMEM_CONFIG_BYTES] = {0};

	/* Ordinary 64-bit numerical configuration; no memory mapped. */
	wire(frame, UINT64_C(0x100000000));
	wire(frame + 8, UINT64_C(0x20000000));
	assert(virtio_pmem_config_decode(frame, sizeof(frame), 0, &config)
	    == 0 && config.region_start == UINT64_C(0x100000000) &&
	    config.region_size == UINT64_C(0x20000000) &&
	    config.region_end == UINT64_C(0x120000000));
	wire(frame, UINT64_C(0x200000000));
	wire(frame + 8, UINT64_C(0x100000000));
	assert(virtio_pmem_config_decode(frame, sizeof(frame), 0, &config)
	    == 0 && config.region_start == UINT64_C(0x200000000) &&
	    config.region_size == UINT64_C(0x100000000) &&
	    config.region_end == UINT64_C(0x300000000));
	/* Separate shared-region mode is not interpreted here. */
	assert(virtio_pmem_config_decode(NULL, 0, 1, &config) == ENOTSUP &&
	    config.region_end == UINT64_C(0x300000000));
	puts("VirtIO PMEM CPU-only configuration fixture passed");
	return 0;
}
C
"${CC:-cc}" -std=c99 -Wall -Wextra -Werror -pedantic -fsanitize=undefined \
    -fno-sanitize-recover=all -I"$lib" "$tmp/test.c" \
    "$lib/virtio_pmem_core.c" -o "$tmp/test"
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
    -c "$lib/virtio_pmem_core.c" -o "$tmp/pmem32.o"
LC_ALL=C "${READELF:-readelf}" -h "$tmp/pmem32.o" | grep -Eq 'Class:[[:space:]]+ELF32'
echo 'VirtIO PMEM production core ELF32 compile passed'
