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
	struct virtio_console_status status;
	struct virtio_console_config_metadata config;
	struct virtio_console_grid_metadata grid;
	const uint8_t wire[] = { 0x84, 0, 0x2b, 0, 4, 0, 0, 0 };
	uint8_t source[VIRTIO_CONSOLE_CHUNK_MAX + 1], dest[sizeof(source)];
	const uint8_t fragment[] = { 'a', 0, '\n', '\r', 'b' };
	size_t copied;
	uint64_t ticket = 0, previous, rx_ticket = 0, previous_rx;
	size_t reserved;
	for (size_t i = 0; i < sizeof(source); i++)
		source[i] = (uint8_t)i;

	/* The dimensions apply only to port zero; optional fields are
	 * meaningful only with their corresponding feature. */
	assert(virtio_console_config_decode(NULL, 0, 0, &config) == 0 &&
	    !config.size_present && !config.max_ports_present);
	assert(virtio_console_config_decode(wire, 4,
	    VIRTIO_CONSOLE_METADATA_SIZE, &config) == 0 &&
	    config.size_present && config.cols == 132 && config.rows == 43 &&
	    !config.max_ports_present && config.max_ports == 0);
	assert(virtio_console_config_decode(wire, sizeof(wire),
	    VIRTIO_CONSOLE_METADATA_MULTIPORT, &config) == 0 &&
	    !config.size_present && config.cols == 0 && config.rows == 0 &&
	    config.max_ports_present && config.max_ports == 4);
	assert(virtio_console_config_decode(wire, sizeof(wire),
	    VIRTIO_CONSOLE_METADATA_SIZE |
	    VIRTIO_CONSOLE_METADATA_MULTIPORT, &config) == 0 &&
	    config.size_present && config.cols == 132 && config.rows == 43 &&
	    config.max_ports_present && config.max_ports == 4);
	assert(virtio_console_config_decode(wire, 4,
	    VIRTIO_CONSOLE_METADATA_MULTIPORT, &config) == EINVAL &&
	    config.size_present && config.max_ports == 4);

	/* Nominal text geometry from supplied port-zero metadata only. */
	assert(virtio_console_grid_describe(&config, &grid) == 0 &&
	    grid.size_present && grid.grid_present && grid.cols == 132 &&
	    grid.rows == 43 && grid.cells == 5676);
	{
		const uint8_t standard[] = {80, 0, 25, 0};
		const uint8_t no_rows[] = {80, 0, 0, 0};

		assert(virtio_console_config_decode(standard, sizeof(standard),
		    VIRTIO_CONSOLE_METADATA_SIZE, &config) == 0);
		assert(virtio_console_grid_describe(&config, &grid) == 0 &&
		    grid.size_present && grid.grid_present && grid.cols == 80 &&
		    grid.rows == 25 && grid.cells == 2000);
		assert(virtio_console_config_decode(no_rows, sizeof(no_rows),
		    VIRTIO_CONSOLE_METADATA_SIZE, &config) == 0);
		assert(virtio_console_grid_describe(&config, &grid) == 0 &&
		    grid.size_present && !grid.grid_present && grid.cols == 80 &&
		    grid.rows == 0 && grid.cells == 0);
	}
	assert(virtio_console_config_decode(NULL, 0, 0, &config) == 0);
	assert(virtio_console_grid_describe(&config, &grid) == 0 &&
	    !grid.size_present && !grid.grid_present && grid.cols == 0 &&
	    grid.rows == 0 && grid.cells == 0);

	virtio_console_core_init(&core);
	assert(virtio_console_core_status(&core, &status) == 0 &&
	    !status.stopped && status.rx_room == VIRTIO_CONSOLE_CHUNK_MAX &&
	    status.tx_room == VIRTIO_CONSOLE_CHUNK_MAX &&
	    status.rx_reserved == 0 && status.tx_reserved == 0 &&
	    status.rx_readable == 0 && status.tx_staged == 0);
	assert(virtio_console_core_rx_room(&core) == VIRTIO_CONSOLE_CHUNK_MAX);
	assert(virtio_console_core_read(&core, dest, sizeof(dest), &copied) ==
	    EAGAIN && copied == 0);
	assert(virtio_console_core_rx_prepare(&core, 0, &reserved, &rx_ticket)
	    == 0 && reserved == 0 && rx_ticket == 0);
	assert(virtio_console_core_rx_prepare(&core, sizeof(source), &reserved,
	    &rx_ticket) == 0 && reserved == VIRTIO_CONSOLE_CHUNK_MAX &&
	    rx_ticket == 1);
	assert(virtio_console_core_status(&core, &status) == 0 &&
	    status.rx_reserved == VIRTIO_CONSOLE_CHUNK_MAX &&
	    status.rx_readable == 0 && status.rx_room == 0);
	assert(virtio_console_core_rx_room(&core) == 0);
	assert(virtio_console_core_read(&core, dest, sizeof(dest), &copied) ==
	    EAGAIN && copied == 0);
	assert(virtio_console_core_rx_prepare(&core, 1, &reserved, &rx_ticket)
	    == EBUSY && reserved == 0 && rx_ticket == 1);
	assert(virtio_console_core_rx_complete(&core, rx_ticket, source,
	    sizeof(source)-1) == 0);
	assert(virtio_console_core_rx_room(&core) == 0);
	assert(virtio_console_core_rx_prepare(&core, sizeof(fragment),
	    &reserved, &rx_ticket) == EAGAIN && reserved == 0);
	memset(dest, 0xcc, sizeof(dest));
	assert(virtio_console_core_read(&core, dest, 17, &copied) == 0 &&
	    copied == 17 && !memcmp(dest, source, 17) && dest[17] == 0xcc);
	assert(virtio_console_core_rx_room(&core) == 17);
	previous_rx = rx_ticket;
	assert(virtio_console_core_rx_prepare(&core, 32, &reserved, &rx_ticket)
	    == 0 && reserved == 17 && rx_ticket > previous_rx);
	assert(virtio_console_core_rx_room(&core) == 0);
	/* Reading existing bytes while a receive reservation is pending
	 * frees more space but does not publish new or unreceived data. */
	assert(virtio_console_core_read(&core, dest, 5, &copied) == 0 &&
	    copied == 5 && !memcmp(dest, source + 17, 5));
	assert(virtio_console_core_rx_room(&core) == 5);
	assert(virtio_console_core_rx_complete(&core, rx_ticket, fragment,
	    sizeof(fragment)) == 0);
	assert(virtio_console_core_rx_room(&core) == 17);
	assert(virtio_console_core_read(&core, dest, sizeof(dest), &copied) == 0 &&
	    copied == sizeof(source) - 1 - 22 + sizeof(fragment) &&
	    !memcmp(dest, source + 22, sizeof(source) - 1 - 22) &&
	    !memcmp(dest + sizeof(source) - 1 - 22, fragment, sizeof(fragment)));
	assert(virtio_console_core_rx_room(&core) == VIRTIO_CONSOLE_CHUNK_MAX);
	for (size_t i = 0; i < sizeof(core.rx.bytes); i++)
		assert(core.rx.bytes[i] == 0);
	/* An empty completion releases its reservation without publishing
	 * data, and the next reservation gets a distinct ticket. */
	assert(virtio_console_core_rx_prepare(&core, 32, &reserved, &rx_ticket)
	    == 0 && reserved == 32);
	previous_rx = rx_ticket;
	assert(virtio_console_core_rx_complete(&core, rx_ticket, NULL, 0) == 0);
	assert(virtio_console_core_rx_room(&core) == VIRTIO_CONSOLE_CHUNK_MAX);
	assert(virtio_console_core_read(&core, dest, 1, &copied) == EAGAIN);
	assert(virtio_console_core_rx_prepare(&core, 32, &reserved, &rx_ticket)
	    == 0 && rx_ticket > previous_rx);
	assert(virtio_console_core_rx_complete(&core, rx_ticket, NULL, 0) == 0);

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
	assert(virtio_console_core_status(&core, &status) == 0 &&
	    status.tx_staged == VIRTIO_CONSOLE_CHUNK_MAX &&
	    status.tx_reserved == 17 && status.tx_room == 0);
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
	assert(virtio_console_core_rx_prepare(&core, sizeof(fragment),
	    &reserved, &rx_ticket) == 0 && reserved == sizeof(fragment));
	assert(virtio_console_core_write(&core, fragment, sizeof(fragment), &copied)
	    == 0 && copied == sizeof(fragment));
	assert(virtio_console_core_tx_prepare(&core, dest, sizeof(dest), &copied, &ticket)
	    == 0 && copied == sizeof(fragment));
	virtio_console_core_stop(&core);
	virtio_console_core_stop(&core);
	assert(virtio_console_core_status(&core, &status) == 0 &&
	    status.stopped && status.rx_room == 0 && status.tx_room == 0 &&
	    status.rx_reserved == 0 && status.tx_reserved == 0 &&
	    status.rx_readable == 0 && status.tx_staged == 0);
	assert(virtio_console_core_rx_room(&core) == 0);
	assert(virtio_console_core_read(&core, dest, sizeof(dest), &copied) ==
	    EIO && copied == 0);
	assert(virtio_console_core_rx_complete(&core, rx_ticket, fragment,
	    sizeof(fragment)) == EIO);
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
	/* A new RX reservation has a distinct ticket, even if the earlier
	 * operation received no bytes. A wrong logical association must
	 * not publish another sequence. */
	virtio_console_core_init(&core);
	assert(virtio_console_core_rx_prepare(&core, 12, &reserved, &rx_ticket)
	    == 0 && reserved == 12);
	assert(virtio_console_core_rx_complete(&core, rx_ticket, NULL, 0) == 0);
	previous_rx = rx_ticket;
	assert(virtio_console_core_rx_prepare(&core, 12, &reserved, &rx_ticket)
	    == 0 && rx_ticket != previous_rx);
	assert(virtio_console_core_rx_complete(&core, previous_rx, fragment,
	    sizeof(fragment)) == EINVAL);
	assert(virtio_console_core_read(&core, dest, sizeof(dest), &copied) ==
	    EIO && copied == 0);
	puts("VirtIO console CPU-only RX/TX reservation and stop fixtures passed");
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
