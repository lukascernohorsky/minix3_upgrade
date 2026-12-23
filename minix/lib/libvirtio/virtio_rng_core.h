/*
 * Portable staging core for a future VirtIO entropy device service.
 * MINIX BSD license. No PCI, DMA, IRQ, grant or random-pool operations.
 */
#ifndef MINIX_LIBVIRTIO_RNG_CORE_H
#define MINIX_LIBVIRTIO_RNG_CORE_H

#include <stddef.h>
#include <stdint.h>

#define VIRTIO_RNG_CHUNK_MAX 256U

enum virtio_rng_phase {
	VIRTIO_RNG_IDLE = 0,
	VIRTIO_RNG_WAITING,
	VIRTIO_RNG_BUFFERED,
	VIRTIO_RNG_STOPPED
};

struct virtio_rng_core {
	enum virtio_rng_phase phase;
	size_t requested;
	size_t available;
	uint64_t last_ticket, pending_ticket;
	uint8_t bytes[VIRTIO_RNG_CHUNK_MAX];
};

/* Local scheduling snapshot. No entropy data, ticket or device status. */
struct virtio_rng_status {
	enum virtio_rng_phase phase;
	size_t requested;
	size_t available;
};

/*
 * Single-threaded service helper. The caller owns all hardware/transport
 * resources. Caller buffers must not overlap the core. init/stop
 * require a non-NULL core; init is only for a newly allocated core,
 * not DMA reset.
 *
 * begin reserves a logical read and returns a nonzero, monotonically
 * increasing ticket (output unchanged on error). complete accepts
 * ordinary CPU memory only for that ticket after the caller has
 * independently confirmed a transport completion. Tickets distinguish
 * requests within this instance only; they are not device-defined IDs
 * or proof of ownership/completion. Short and empty successful
 * completions are permitted.
 * take consumes at most the available bytes, never padding.
 * stop discards all staged data and permanently disables this instance;
 * it is not evidence that a device stopped DMA.
 */
void virtio_rng_core_init(struct virtio_rng_core *);
int virtio_rng_core_begin(struct virtio_rng_core *, size_t, uint64_t *);
int virtio_rng_core_complete(struct virtio_rng_core *, uint64_t,
    const uint8_t *, size_t);
int virtio_rng_core_take(struct virtio_rng_core *, uint8_t *, size_t, size_t *);
/* The caller serializes access and supplies a separate output object. */
int virtio_rng_core_status(const struct virtio_rng_core *,
    struct virtio_rng_status *);
void virtio_rng_core_stop(struct virtio_rng_core *);

#endif
