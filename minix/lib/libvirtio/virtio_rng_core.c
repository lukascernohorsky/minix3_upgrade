/* Portable VirtIO entropy staging core. MINIX BSD license. */
#include <errno.h>
#include <string.h>

#include "virtio_rng_core.h"

void
virtio_rng_core_init(struct virtio_rng_core *core)
{
	memset(core, 0, sizeof(*core));
}

void
virtio_rng_core_stop(struct virtio_rng_core *core)
{
	memset(core, 0, sizeof(*core));
	core->phase = VIRTIO_RNG_STOPPED;
}

int
virtio_rng_core_begin(struct virtio_rng_core *core, size_t requested,
    uint64_t *ticket)
{
	if (core == NULL || ticket == NULL || requested == 0 ||
	    requested > VIRTIO_RNG_CHUNK_MAX)
		return EINVAL;
	if (core->phase == VIRTIO_RNG_STOPPED)
		return EIO;
	if (core->phase != VIRTIO_RNG_IDLE)
		return EBUSY;
	if (core->last_ticket == UINT64_MAX) {
		virtio_rng_core_stop(core);
		return EOVERFLOW;
	}

	core->requested = requested;
	core->pending_ticket = ++core->last_ticket;
	core->phase = VIRTIO_RNG_WAITING;
	*ticket = core->pending_ticket;
	return 0;
}

int
virtio_rng_core_complete(struct virtio_rng_core *core, uint64_t ticket,
    const uint8_t *bytes, size_t received)
{
	if (core == NULL)
		return EINVAL;
	if (core->phase == VIRTIO_RNG_STOPPED)
		return EIO;
	if (core->phase != VIRTIO_RNG_WAITING || ticket == 0 ||
	    ticket != core->pending_ticket || received > core->requested ||
	    received > VIRTIO_RNG_CHUNK_MAX || (received != 0 && bytes == NULL)) {
		virtio_rng_core_stop(core);
		return EINVAL;
	}

	if (received != 0)
		memcpy(core->bytes, bytes, received);
	core->requested = 0;
	core->pending_ticket = 0;
	core->available = received;
	core->phase = received ? VIRTIO_RNG_BUFFERED : VIRTIO_RNG_IDLE;
	return 0;
}

int
virtio_rng_core_take(struct virtio_rng_core *core,
    uint8_t *dest, size_t requested, size_t *copied)
{
	size_t count, remaining;

	if (copied == NULL)
		return EINVAL;
	*copied = 0;
	if (core == NULL || (requested != 0 && dest == NULL))
		return EINVAL;
	if (core->phase == VIRTIO_RNG_STOPPED)
		return EIO;
	if (requested == 0)
		return 0;
	if (core->phase != VIRTIO_RNG_BUFFERED)
		return EAGAIN;

	count = requested < core->available ? requested : core->available;
	remaining = core->available - count;
	memcpy(dest, core->bytes, count);
	memmove(core->bytes, core->bytes + count, remaining);
	memset(core->bytes + remaining, 0, sizeof(core->bytes) - remaining);
	core->available = remaining;
	if (remaining == 0)
		core->phase = VIRTIO_RNG_IDLE;
	*copied = count;
	return 0;
}

int
virtio_rng_core_status(const struct virtio_rng_core *core,
    struct virtio_rng_status *status)
{
	if (core == NULL || status == NULL)
		return EINVAL;

	status->phase = core->phase;
	status->requested = core->requested;
	status->available = core->available;
	return 0;
}
