#!/bin/sh
# Verify CPU-only staging for an opt-in future VirtIO entropy service.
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
#include <string.h>
#include "virtio_rng_core.h"

int main(void)
{
	struct virtio_rng_core core;
	uint8_t source[VIRTIO_RNG_CHUNK_MAX], dest[VIRTIO_RNG_CHUNK_MAX + 1];
	size_t copied;
	for (size_t i = 0; i < sizeof(source); i++)
		source[i] = (uint8_t)(i + 1);

	virtio_rng_core_init(&core);
	assert(virtio_rng_core_take(&core, dest, sizeof(dest), &copied) ==
	    EAGAIN && copied == 0);
	assert(virtio_rng_core_begin(&core, 0) == EINVAL);
	assert(virtio_rng_core_begin(&core, sizeof(source) + 1) == EINVAL);
	assert(virtio_rng_core_begin(&core, sizeof(source)) == 0);
	assert(virtio_rng_core_begin(&core, 1) == EBUSY);
	assert(virtio_rng_core_take(&core, dest, sizeof(dest), &copied) ==
	    EAGAIN && copied == 0);
	assert(virtio_rng_core_complete(&core, source, sizeof(source)) == 0);
	assert(virtio_rng_core_begin(&core, 1) == EBUSY);
	memset(dest, 0xcc, sizeof(dest));
	assert(virtio_rng_core_take(&core, dest, 17, &copied) == 0 &&
	    copied == 17 && !memcmp(dest, source, 17) && dest[17] == 0xcc);
	assert(virtio_rng_core_take(&core, dest, sizeof(dest), &copied) == 0 &&
	    copied == sizeof(source) - 17 &&
	    !memcmp(dest, source + 17, copied) && dest[copied] == 0xcc);
	assert(core.phase == VIRTIO_RNG_IDLE);
	for (size_t i = 0; i < sizeof(core.bytes); i++)
		assert(core.bytes[i] == 0);

	/* An empty completion remains empty; a short completion returns
	 * precisely what was supplied. No synthetic entropy or padding. */
	assert(virtio_rng_core_begin(&core, 32) == 0);
	assert(virtio_rng_core_complete(&core, NULL, 0) == 0);
	assert(virtio_rng_core_take(&core, dest, 1, &copied) == EAGAIN);
	assert(virtio_rng_core_begin(&core, 32) == 0);
	assert(virtio_rng_core_complete(&core, source, 3) == 0);
	assert(virtio_rng_core_take(&core, NULL, 0, &copied) == 0 && copied == 0);
	memset(dest, 0xcc, sizeof(dest));
	assert(virtio_rng_core_take(&core, dest, 32, &copied) == 0 &&
	    copied == 3 && !memcmp(dest, source, 3) && dest[3] == 0xcc);

	/* Stopping a staged read discards the bytes and leaves no data to
	 * deliver. Stop is idempotent and has no hardware effects. */
	assert(virtio_rng_core_begin(&core, 5) == 0);
	assert(virtio_rng_core_complete(&core, source, 5) == 0);
	virtio_rng_core_stop(&core);
	virtio_rng_core_stop(&core);
	assert(virtio_rng_core_take(&core, dest, 5, &copied) == EIO &&
	    copied == 0);
	assert(virtio_rng_core_begin(&core, 5) == EIO);
	for (size_t i = 0; i < sizeof(core.bytes); i++)
		assert(core.bytes[i] == 0);

	/* New instance: stopping while awaiting completion must not admit
	 * late bytes. The surrounding transport owns teardown. */
	virtio_rng_core_init(&core);
	assert(virtio_rng_core_begin(&core, 5) == 0);
	virtio_rng_core_stop(&core);
	assert(virtio_rng_core_complete(&core, source, 5) == EIO);
	assert(virtio_rng_core_take(&core, dest, 5, &copied) == EIO);
	puts("VirtIO RNG CPU-only staging and lifecycle fixtures passed");
	return 0;
}
C
"${CC:-cc}" -std=c99 -Wall -Wextra -Werror -pedantic -fsanitize=undefined \
    -fno-sanitize-recover=all -I"$lib" "$tmp/test.c" \
    "$lib/virtio_rng_core.c" -o "$tmp/test"
"$tmp/test"
# Compile the production object with actual MINIX i386 headers.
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
    -c "$lib/virtio_rng_core.c" -o "$tmp/rng32.o"
LC_ALL=C "${READELF:-readelf}" -h "$tmp/rng32.o" | grep -Eq 'Class:[[:space:]]+ELF32'
echo 'VirtIO RNG production core ELF32 compile passed'
