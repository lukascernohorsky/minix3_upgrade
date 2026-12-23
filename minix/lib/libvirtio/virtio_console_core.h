/*
 * Portable staging core for a future single-port VirtIO console service.
 * MINIX BSD license. No PCI, DMA, IRQ, terminal or device operations.
 */
#ifndef MINIX_LIBVIRTIO_CONSOLE_CORE_H
#define MINIX_LIBVIRTIO_CONSOLE_CORE_H

#include <stddef.h>
#include <stdint.h>

#define VIRTIO_CONSOLE_CHUNK_MAX 256U

struct virtio_console_buffer {
	size_t used;
	uint8_t bytes[VIRTIO_CONSOLE_CHUNK_MAX];
};

struct virtio_console_core {
	struct virtio_console_buffer rx, tx;
	size_t tx_reserved;
	uint64_t last_tx_ticket, pending_tx_ticket;
	int stopped;
};

/*
 * Single-threaded raw byte stream helper. Caller buffers must not
 * overlap the core. init/stop require a non-NULL core; init is only for
 * a newly allocated instance. stop discards both directions and is
 * not proof of DMA quiescence. It permanently stops this instance.
 *
 * RX: rx_room reports the capacity to reserve before receiving.
 * rx_accept takes an independently completed sequence in CPU memory,
 * all or nothing; read consumes only accepted bytes.
 *
 * TX: write may consume part of caller input; tx_prepare copies a
 * staged prefix without consuming it. Only one logical reservation
 * is allowed. A nonempty reservation returns a unique increasing local
 * ticket (zero for a successful empty reservation, unchanged on error).
 * tx_complete removes that exact prefix only for the matching ticket
 * after the caller independently confirms transport completion.
 * Tickets identify reservations within this core instance, not transport
 * resources, device IDs or delivery to a host terminal. An ambiguous transport
 * result must stop the core rather than blindly retry a prefix.
 *
 * This helper neither owns transport resources nor replaces the system
 * console. No line discipline, multiport, or console controls.
 */
void virtio_console_core_init(struct virtio_console_core *);
size_t virtio_console_core_rx_room(const struct virtio_console_core *);
int virtio_console_core_rx_accept(struct virtio_console_core *,
    const uint8_t *, size_t);
int virtio_console_core_read(struct virtio_console_core *, uint8_t *,
    size_t, size_t *);
int virtio_console_core_write(struct virtio_console_core *, const uint8_t *,
    size_t, size_t *);
int virtio_console_core_tx_prepare(struct virtio_console_core *, uint8_t *,
    size_t, size_t *, uint64_t *);
int virtio_console_core_tx_complete(struct virtio_console_core *, uint64_t);
void virtio_console_core_stop(struct virtio_console_core *);

#endif
