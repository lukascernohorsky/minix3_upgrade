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
	struct virtio_rng_status status;
	uint8_t source[VIRTIO_RNG_CHUNK_MAX], dest[VIRTIO_RNG_CHUNK_MAX + 1];
	size_t copied;
	uint64_t ticket = 0, previous;
	for (size_t i = 0; i < sizeof(source); i++)
		source[i] = (uint8_t)(i + 1);

	virtio_rng_core_init(&core);
	assert(virtio_rng_core_status(&core, &status) == 0 &&
	    status.phase == VIRTIO_RNG_IDLE && status.requested == 0 &&
	    status.available == 0);
	assert(virtio_rng_core_take(&core, dest, sizeof(dest), &copied) ==
	    EAGAIN && copied == 0);
	assert(virtio_rng_core_begin(&core, 0, &ticket) == EINVAL);
	assert(virtio_rng_core_begin(&core, sizeof(source) + 1, &ticket) == EINVAL);
	assert(virtio_rng_core_begin(&core, sizeof(source), &ticket) == 0 &&
	    ticket == 1);
	assert(virtio_rng_core_status(&core, &status) == 0 &&
	    status.phase == VIRTIO_RNG_WAITING &&
	    status.requested == sizeof(source) && status.available == 0);
	assert(virtio_rng_core_begin(&core, 1, &ticket) == EBUSY && ticket == 1);
	assert(virtio_rng_core_take(&core, dest, sizeof(dest), &copied) ==
	    EAGAIN && copied == 0);
	assert(virtio_rng_core_complete(&core, ticket, source, sizeof(source)) == 0);
	assert(virtio_rng_core_status(&core, &status) == 0 &&
	    status.phase == VIRTIO_RNG_BUFFERED && status.requested == 0 &&
	    status.available == sizeof(source));
	assert(virtio_rng_core_begin(&core, 1, &ticket) == EBUSY);
	memset(dest, 0xcc, sizeof(dest));
	assert(virtio_rng_core_take(&core, dest, 17, &copied) == 0 &&
	    copied == 17 && !memcmp(dest, source, 17) && dest[17] == 0xcc);
	assert(virtio_rng_core_status(&core, &status) == 0 &&
	    status.phase == VIRTIO_RNG_BUFFERED &&
	    status.available == sizeof(source) - 17);
	assert(virtio_rng_core_take(&core, dest, sizeof(dest), &copied) == 0 &&
	    copied == sizeof(source) - 17 &&
	    !memcmp(dest, source + 17, copied) && dest[copied] == 0xcc);
	assert(core.phase == VIRTIO_RNG_IDLE);
	for (size_t i = 0; i < sizeof(core.bytes); i++)
		assert(core.bytes[i] == 0);

	/* An empty completion remains empty; a short completion returns
	 * precisely what was supplied. No synthetic entropy or padding. */
	previous = ticket;
	assert(virtio_rng_core_begin(&core, 32, &ticket) == 0 &&
	    ticket > previous);
	assert(virtio_rng_core_complete(&core, ticket, NULL, 0) == 0);
	assert(virtio_rng_core_take(&core, dest, 1, &copied) == EAGAIN);
	previous = ticket;
	assert(virtio_rng_core_begin(&core, 32, &ticket) == 0 &&
	    ticket > previous);
	assert(virtio_rng_core_complete(&core, ticket, source, 3) == 0);
	assert(virtio_rng_core_take(&core, NULL, 0, &copied) == 0 && copied == 0);
	memset(dest, 0xcc, sizeof(dest));
	assert(virtio_rng_core_take(&core, dest, 32, &copied) == 0 &&
	    copied == 3 && !memcmp(dest, source, 3) && dest[3] == 0xcc);

	/* Stopping a staged read discards the bytes and leaves no data to
	 * deliver. Stop is idempotent and has no hardware effects. */
	assert(virtio_rng_core_begin(&core, 5, &ticket) == 0);
	assert(virtio_rng_core_complete(&core, ticket, source, 5) == 0);
	virtio_rng_core_stop(&core);
	virtio_rng_core_stop(&core);
	assert(virtio_rng_core_status(&core, &status) == 0 &&
	    status.phase == VIRTIO_RNG_STOPPED && status.requested == 0 &&
	    status.available == 0);
	assert(virtio_rng_core_take(&core, dest, 5, &copied) == EIO &&
	    copied == 0);
	assert(virtio_rng_core_begin(&core, 5, &ticket) == EIO);
	for (size_t i = 0; i < sizeof(core.bytes); i++)
		assert(core.bytes[i] == 0);

	/* New instance: stopping while awaiting completion must not admit
	 * late bytes. The surrounding transport owns teardown. */
	virtio_rng_core_init(&core);
	assert(virtio_rng_core_begin(&core, 5, &ticket) == 0);
	virtio_rng_core_stop(&core);
	assert(virtio_rng_core_complete(&core, ticket, source, 5) == EIO);
	assert(virtio_rng_core_take(&core, dest, 5, &copied) == EIO);
	/* Routine logical identity check: after one successful completion
	 * a later reservation has a distinct ticket. A wrong association
	 * stops this CPU-only instance without publishing bytes. */
	virtio_rng_core_init(&core);
	assert(virtio_rng_core_begin(&core, 5, &ticket) == 0);
	assert(virtio_rng_core_complete(&core, ticket, NULL, 0) == 0);
	previous = ticket;
	assert(virtio_rng_core_begin(&core, 5, &ticket) == 0 &&
	    ticket != previous);
	assert(virtio_rng_core_complete(&core, previous, source, 5) == EINVAL);
	assert(virtio_rng_core_take(&core, dest, 5, &copied) == EIO && copied == 0);
	puts("VirtIO RNG CPU-only staging, ticket and lifecycle fixtures passed");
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
