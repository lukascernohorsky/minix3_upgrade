#!/bin/sh
# Verify CPU-only staging for an opt-in future VirtIO console service.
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
#include "virtio_console_core.h"

int main(void)
{
	struct virtio_console_core core;
	uint8_t source[VIRTIO_CONSOLE_CHUNK_MAX + 1], dest[sizeof(source)];
	const uint8_t fragment[] = { 'a', 0, '\n', '\r', 'b' };
	size_t copied;
	uint64_t ticket = 0, previous;
	for (size_t i = 0; i < sizeof(source); i++)
		source[i] = (uint8_t)i;

	virtio_console_core_init(&core);
	assert(virtio_console_core_rx_room(&core) == VIRTIO_CONSOLE_CHUNK_MAX);
	assert(virtio_console_core_read(&core, dest, sizeof(dest), &copied) ==
	    EAGAIN && copied == 0);
	assert(virtio_console_core_rx_accept(&core, NULL, 0) == 0);
	assert(virtio_console_core_rx_accept(&core, source, sizeof(source)) ==
	    EINVAL);
	assert(virtio_console_core_rx_accept(&core, source, sizeof(source)-1) == 0);
	assert(virtio_console_core_rx_room(&core) == 0);
	assert(virtio_console_core_rx_accept(&core, fragment, sizeof(fragment)) ==
	    EAGAIN);
	memset(dest, 0xcc, sizeof(dest));
	assert(virtio_console_core_read(&core, dest, 17, &copied) == 0 &&
	    copied == 17 && !memcmp(dest, source, 17) && dest[17] == 0xcc);
	assert(virtio_console_core_rx_room(&core) == 17);
	assert(virtio_console_core_rx_accept(&core, fragment, sizeof(fragment)) == 0);
	assert(virtio_console_core_read(&core, dest, sizeof(dest), &copied) == 0 &&
	    copied == sizeof(source) - 1 - 17 + sizeof(fragment) &&
	    !memcmp(dest, source + 17, sizeof(source) - 1 - 17) &&
	    !memcmp(dest + sizeof(source) - 1 - 17, fragment, sizeof(fragment)));
	assert(virtio_console_core_rx_room(&core) == VIRTIO_CONSOLE_CHUNK_MAX);
	for (size_t i = 0; i < sizeof(core.rx.bytes); i++)
		assert(core.rx.bytes[i] == 0);

	/* TX keeps the selected prefix staged until transport completion.
	 * Partial writes leave the rejected suffix in caller ownership. */
	assert(virtio_console_core_tx_prepare(&core, dest, sizeof(dest), &copied, &ticket)
	    == EAGAIN && copied == 0);
	assert(virtio_console_core_tx_prepare(&core, NULL, 0, &copied, &ticket)
	    == 0 && copied == 0 && ticket == 0);
	assert(virtio_console_core_write(&core, source, sizeof(source), &copied)
	    == 0 && copied == sizeof(source) - 1);
	assert(virtio_console_core_write(&core, fragment, sizeof(fragment), &copied)
	    == EAGAIN && copied == 0);
	assert(virtio_console_core_tx_prepare(&core, dest, 17, &copied, &ticket) == 0 &&
	    copied == 17 && ticket == 1 && !memcmp(dest, source, 17));
	assert(virtio_console_core_tx_prepare(&core, dest, 17, &copied, &ticket) ==
	    EBUSY && copied == 0 && ticket == 1);
	assert(virtio_console_core_tx_prepare(&core, NULL, 0, &copied, &ticket)
	    == EBUSY && copied == 0 && ticket == 1);
	assert(virtio_console_core_tx_complete(&core, ticket) == 0);
	assert(virtio_console_core_write(&core, fragment, sizeof(fragment), &copied)
	    == 0 && copied == sizeof(fragment));
	previous = ticket;
	assert(virtio_console_core_tx_prepare(&core, dest, sizeof(dest), &copied, &ticket)
	    == 0 && ticket > previous &&
	    copied == sizeof(source) - 1 - 17 + sizeof(fragment) &&
	    !memcmp(dest, source + 17, sizeof(source) - 1 - 17) &&
	    !memcmp(dest + sizeof(source) - 1 - 17, fragment, sizeof(fragment)));
	assert(virtio_console_core_tx_complete(&core, ticket) == 0);
	assert(virtio_console_core_tx_prepare(&core, dest, 1, &copied, &ticket) == EAGAIN);
	for (size_t i = 0; i < sizeof(core.tx.bytes); i++)
		assert(core.tx.bytes[i] == 0);

	/* Both streams can stage simultaneously; stopping discards both
	 * and refuses late delivery. No device action is implied. */
	assert(virtio_console_core_rx_accept(&core, fragment, sizeof(fragment)) == 0);
	assert(virtio_console_core_write(&core, fragment, sizeof(fragment), &copied)
	    == 0 && copied == sizeof(fragment));
	assert(virtio_console_core_tx_prepare(&core, dest, sizeof(dest), &copied, &ticket)
	    == 0 && copied == sizeof(fragment));
	virtio_console_core_stop(&core);
	virtio_console_core_stop(&core);
	assert(virtio_console_core_rx_room(&core) == 0);
	assert(virtio_console_core_read(&core, dest, sizeof(dest), &copied) ==
	    EIO && copied == 0);
	assert(virtio_console_core_rx_accept(&core, fragment, sizeof(fragment)) == EIO);
	assert(virtio_console_core_tx_complete(&core, ticket) == EIO);
	assert(virtio_console_core_write(&core, source, 1, &copied) == EIO &&
	    copied == 0);
	for (size_t i = 0; i < sizeof(core.rx.bytes); i++)
		assert(core.rx.bytes[i] == 0 && core.tx.bytes[i] == 0);
	/* New instance: different logical reservations identify different
	 * prefixes, even when both hold identical byte sequences. */
	virtio_console_core_init(&core);
	assert(virtio_console_core_write(&core, fragment, sizeof(fragment), &copied)
	    == 0 && copied == sizeof(fragment));
	assert(virtio_console_core_tx_prepare(&core, dest, sizeof(dest), &copied,
	    &ticket) == 0);
	assert(virtio_console_core_tx_complete(&core, ticket) == 0);
	previous = ticket;
	assert(virtio_console_core_write(&core, fragment, sizeof(fragment), &copied)
	    == 0 && copied == sizeof(fragment));
	assert(virtio_console_core_tx_prepare(&core, dest, sizeof(dest), &copied,
	    &ticket) == 0 && ticket != previous);
	assert(virtio_console_core_tx_complete(&core, previous) == EINVAL);
	assert(virtio_console_core_tx_complete(&core, ticket) == EIO);
	puts("VirtIO console CPU-only ingress, egress, ticket and stop fixtures passed");
	return 0;
}
C
"${CC:-cc}" -std=c99 -Wall -Wextra -Werror -pedantic -fsanitize=undefined \
    -fno-sanitize-recover=all -I"$lib" "$tmp/test.c" \
    "$lib/virtio_console_core.c" -o "$tmp/test"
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
    -c "$lib/virtio_console_core.c" -o "$tmp/console32.o"
LC_ALL=C "${READELF:-readelf}" -h "$tmp/console32.o" | grep -Eq 'Class:[[:space:]]+ELF32'
echo 'VirtIO console production core ELF32 compile passed'
