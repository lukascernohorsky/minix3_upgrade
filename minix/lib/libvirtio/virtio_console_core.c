/* Portable VirtIO console staging core. MINIX BSD license. */
#include <errno.h>
#include <string.h>

#include "virtio_console_core.h"

static size_t
room(const struct virtio_console_buffer *buffer)
{
	return sizeof(buffer->bytes) - buffer->used;
}

static void
append(struct virtio_console_buffer *buffer, const uint8_t *source,
    size_t count)
{
	if (count != 0)
		memcpy(buffer->bytes + buffer->used, source, count);
	buffer->used += count;
}

static void
consume(struct virtio_console_buffer *buffer, size_t count)
{
	buffer->used -= count;
	memmove(buffer->bytes, buffer->bytes + count, buffer->used);
	memset(buffer->bytes + buffer->used, 0,
	    sizeof(buffer->bytes) - buffer->used);
}

void
virtio_console_core_init(struct virtio_console_core *core)
{
	memset(core, 0, sizeof(*core));
}

size_t
virtio_console_core_rx_room(const struct virtio_console_core *core)
{
	size_t available;

	if (core == NULL || core->stopped)
		return 0;
	available = room(&core->rx);
	return available >= core->rx_reserved ?
	    available - core->rx_reserved : 0;
}

int
virtio_console_core_rx_prepare(struct virtio_console_core *core,
    size_t requested, size_t *reserved, uint64_t *ticket)
{
	size_t count, available;

	if (reserved == NULL)
		return EINVAL;
	*reserved = 0;
	if (core == NULL || ticket == NULL)
		return EINVAL;
	if (core->stopped)
		return EIO;
	if (core->rx_reserved != 0)
		return EBUSY;
	if (requested == 0) {
		*ticket = 0;
		return 0;
	}
	available = room(&core->rx);
	if (available == 0)
		return EAGAIN;
	if (core->last_rx_ticket == UINT64_MAX) {
		virtio_console_core_stop(core);
		return EOVERFLOW;
	}

	count = requested < available ? requested : available;
	core->rx_reserved = count;
	core->pending_rx_ticket = ++core->last_rx_ticket;
	*reserved = count;
	*ticket = core->pending_rx_ticket;
	return 0;
}

int
virtio_console_core_rx_complete(struct virtio_console_core *core,
    uint64_t ticket, const uint8_t *bytes, size_t count)
{
	if (core == NULL)
		return EINVAL;
	if (core->stopped)
		return EIO;
	if (core->rx_reserved == 0)
		return EINVAL;
	if (ticket == 0 || ticket != core->pending_rx_ticket ||
	    count > core->rx_reserved || count > room(&core->rx) ||
	    (count != 0 && bytes == NULL)) {
		virtio_console_core_stop(core);
		return EINVAL;
	}

	append(&core->rx, bytes, count);
	core->rx_reserved = 0;
	core->pending_rx_ticket = 0;
	return 0;
}

int
virtio_console_core_read(struct virtio_console_core *core,
    uint8_t *dest, size_t requested, size_t *copied)
{
	size_t count;

	if (copied == NULL)
		return EINVAL;
	*copied = 0;
	if (core == NULL || (requested != 0 && dest == NULL))
		return EINVAL;
	if (core->stopped)
		return EIO;
	if (requested == 0)
		return 0;
	if (core->rx.used == 0)
		return EAGAIN;

	count = requested < core->rx.used ? requested : core->rx.used;
	memcpy(dest, core->rx.bytes, count);
	consume(&core->rx, count);
	*copied = count;
	return 0;
}

int
virtio_console_core_write(struct virtio_console_core *core,
    const uint8_t *source, size_t requested, size_t *copied)
{
	size_t count, available;

	if (copied == NULL)
		return EINVAL;
	*copied = 0;
	if (core == NULL || (requested != 0 && source == NULL))
		return EINVAL;
	if (core->stopped)
		return EIO;
	if (requested == 0)
		return 0;
	available = room(&core->tx);
	if (available == 0)
		return EAGAIN;

	count = requested < available ? requested : available;
	append(&core->tx, source, count);
	*copied = count;
	return 0;
}

int
virtio_console_core_tx_prepare(struct virtio_console_core *core,
    uint8_t *dest, size_t requested, size_t *copied, uint64_t *ticket)
{
	size_t count;

	if (copied == NULL)
		return EINVAL;
	*copied = 0;
	if (core == NULL || ticket == NULL ||
	    (requested != 0 && dest == NULL))
		return EINVAL;
	if (core->stopped)
		return EIO;
	if (core->tx_reserved != 0)
		return EBUSY;
	if (requested == 0) {
		*ticket = 0;
		return 0;
	}
	if (core->tx.used == 0)
		return EAGAIN;
	if (core->last_tx_ticket == UINT64_MAX) {
		virtio_console_core_stop(core);
		return EOVERFLOW;
	}

	count = requested < core->tx.used ? requested : core->tx.used;
	memcpy(dest, core->tx.bytes, count);
	core->tx_reserved = count;
	core->pending_tx_ticket = ++core->last_tx_ticket;
	*ticket = core->pending_tx_ticket;
	*copied = count;
	return 0;
}

int
virtio_console_core_tx_complete(struct virtio_console_core *core,
    uint64_t ticket)
{
	if (core == NULL)
		return EINVAL;
	if (core->stopped)
		return EIO;
	if (core->tx_reserved == 0)
		return EINVAL;
	if (ticket == 0 || ticket != core->pending_tx_ticket) {
		virtio_console_core_stop(core);
		return EINVAL;
	}

	consume(&core->tx, core->tx_reserved);
	core->tx_reserved = 0;
	core->pending_tx_ticket = 0;
	return 0;
}

void
virtio_console_core_stop(struct virtio_console_core *core)
{
	memset(core, 0, sizeof(*core));
	core->stopped = 1;
}

int
virtio_console_core_status(const struct virtio_console_core *core,
    struct virtio_console_status *status)
{
	if (core == NULL || status == NULL)
		return EINVAL;

	status->stopped = core->stopped;
	status->rx_readable = core->rx.used;
	status->rx_reserved = core->rx_reserved;
	status->rx_room = virtio_console_core_rx_room(core);
	status->tx_staged = core->tx.used;
	status->tx_reserved = core->tx_reserved;
	status->tx_room = core->stopped ? 0 : room(&core->tx);
	return 0;
}

int
virtio_console_config_decode(const uint8_t *p, size_t len, uint64_t features,
    struct virtio_console_config_metadata *config)
{
	struct virtio_console_config_metadata result;

	if (config == NULL || (p == NULL && len != 0))
		return EINVAL;

	memset(&result, 0, sizeof(result));
	if (features & VIRTIO_CONSOLE_METADATA_SIZE) {
		if (len < 4)
			return EINVAL;
		result.cols = (uint16_t)((uint16_t)p[0] |
		    (uint16_t)p[1] << 8);
		result.rows = (uint16_t)((uint16_t)p[2] |
		    (uint16_t)p[3] << 8);
		result.size_present = 1;
	}
	if (features & VIRTIO_CONSOLE_METADATA_MULTIPORT) {
		if (len < 8)
			return EINVAL;
		result.max_ports = (uint32_t)p[4] |
		    (uint32_t)p[5] << 8 | (uint32_t)p[6] << 16 |
		    (uint32_t)p[7] << 24;
		result.max_ports_present = 1;
	}
	*config = result;
	return 0;
}

int
virtio_console_grid_describe(const struct virtio_console_config_metadata *config,
    struct virtio_console_grid_metadata *grid)
{
	struct virtio_console_grid_metadata result;

	if (config == NULL || grid == NULL)
		return EINVAL;

	memset(&result, 0, sizeof(result));
	if (config->size_present) {
		result.size_present = 1;
		result.cols = config->cols;
		result.rows = config->rows;
		if (result.cols != 0 && result.rows != 0) {
			result.grid_present = 1;
			result.cells = (uint32_t)result.cols * result.rows;
		}
	}
	*grid = result;
	return 0;
}
