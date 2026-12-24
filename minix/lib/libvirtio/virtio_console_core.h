/*
 * Portable staging core for a future single-port VirtIO console service.
 * MINIX BSD license. No PCI, DMA, IRQ, terminal or device operations.
 */
#ifndef MINIX_LIBVIRTIO_CONSOLE_CORE_H
#define MINIX_LIBVIRTIO_CONSOLE_CORE_H

#include <stddef.h>
#include <stdint.h>

#define VIRTIO_CONSOLE_CHUNK_MAX 256U

/* VirtIO 1.3, section 5.3. Feature masks, not negotiation operations. */
#define VIRTIO_CONSOLE_METADATA_SIZE UINT64_C(1)
#define VIRTIO_CONSOLE_METADATA_MULTIPORT UINT64_C(2)

struct virtio_console_config_metadata {
	uint16_t cols, rows;
	uint32_t max_ports;
	int size_present, max_ports_present;
};

/*
 * Decode an already coherent CPU-owned modern/x86 config snapshot.
 * Field validity depends only on the supplied negotiated features.
 * Missing optional fields are zero, not guessed; max_ports is a reported
 * limit, never a count of active ports. Zero dimensions are preserved.
 * No control queue, emergency write, transport operation or allocation.
 * On error the output is unmodified. Caller buffers must not overlap.
 */
int virtio_console_config_decode(const uint8_t *, size_t, uint64_t,
    struct virtio_console_config_metadata *);

/*
 * Describe the reported text-grid geometry of port zero. Missing size
 * is distinct from a present report containing a zero dimension.
 * Nonzero dimensions define only a nominal cell count, not a byte
 * buffer size, terminal resize event, device readiness or allocation.
 * No assumed default when the device does not advertise a size.
 */
struct virtio_console_grid_metadata {
	uint16_t cols, rows;
	uint32_t cells;
	int size_present, grid_present;
};

int virtio_console_grid_describe(const struct virtio_console_config_metadata *,
    struct virtio_console_grid_metadata *);

struct virtio_console_buffer {
	size_t used;
	uint8_t bytes[VIRTIO_CONSOLE_CHUNK_MAX];
};

struct virtio_console_core {
	struct virtio_console_buffer rx, tx;
	size_t rx_reserved, tx_reserved;
	uint64_t last_rx_ticket, pending_rx_ticket;
	uint64_t last_tx_ticket, pending_tx_ticket;
	int stopped;
};

/*
 * Local staging status, not a wire/IPC format or transport status.
 * rx_room is unreserved capacity; tx_staged includes tx_reserved.
 * Stopped instances expose zero capacity.
 */
struct virtio_console_status {
	size_t rx_readable, rx_reserved, rx_room;
	size_t tx_staged, tx_reserved, tx_room;
	int stopped;
};

/*
 * Single-threaded raw byte stream helper. Caller buffers must not
 * overlap the core. init/stop require a non-NULL core; init is only for
 * a newly allocated instance. stop discards both directions and is
 * not proof of DMA quiescence. It permanently stops this instance.
 *
 * RX: rx_room reports unreserved capacity. rx_prepare reserves at
 * most the current free capacity (one nonempty reservation at a time),
 * without modifying the readable stream. It returns a nonzero local
 * ticket (zero for a successful empty reservation, unchanged on error).
 * rx_complete accepts an independently completed sequence in CPU memory
 * only for the matching ticket and reserved count. Empty/short results
 * release unused capacity. read consumes only accepted bytes and can
 * continue draining previous data while a reservation is pending.
 *
 * TX: write may consume part of caller input; tx_prepare copies a
 * staged prefix without consuming it. Only one logical reservation
 * is allowed. A nonempty reservation returns a unique increasing local
 * ticket (zero for a successful empty reservation, unchanged on error).
 * tx_complete removes that exact prefix only for the matching ticket
 * after the caller independently confirms transport completion.
 * Tickets identify reservations within a direction of this core instance,
 * not transport resources, device IDs or delivery to a host terminal.
 * An ambiguous transport
 * result must stop the core rather than blindly retry a prefix.
 *
 * This helper neither owns transport resources nor replaces the system
 * console. No line discipline, multiport, or console controls.
 */
void virtio_console_core_init(struct virtio_console_core *);
size_t virtio_console_core_rx_room(const struct virtio_console_core *);
int virtio_console_core_rx_prepare(struct virtio_console_core *,
    size_t, size_t *, uint64_t *);
int virtio_console_core_rx_complete(struct virtio_console_core *,
    uint64_t, const uint8_t *, size_t);
int virtio_console_core_read(struct virtio_console_core *, uint8_t *,
    size_t, size_t *);
int virtio_console_core_write(struct virtio_console_core *, const uint8_t *,
    size_t, size_t *);
int virtio_console_core_tx_prepare(struct virtio_console_core *, uint8_t *,
    size_t, size_t *, uint64_t *);
int virtio_console_core_tx_complete(struct virtio_console_core *, uint64_t);
/* The caller serializes access and supplies a separate output object. */
int virtio_console_core_status(const struct virtio_console_core *,
    struct virtio_console_status *);
void virtio_console_core_stop(struct virtio_console_core *);

#endif
