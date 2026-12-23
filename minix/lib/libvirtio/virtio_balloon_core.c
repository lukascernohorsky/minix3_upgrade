/* CPU-only VirtIO balloon metadata helpers. MINIX BSD license. */
#include <errno.h>
#include <string.h>

#include "virtio_balloon_core.h"

static uint16_t
le16(const uint8_t *p)
{
	return (uint16_t)p[0] | (uint16_t)p[1] << 8;
}

static uint32_t
le32(const uint8_t *p)
{
	return (uint32_t)le16(p) | (uint32_t)le16(p + 2) << 16;
}

static uint64_t
le64(const uint8_t *p)
{
	return (uint64_t)le32(p) | (uint64_t)le32(p + 4) << 32;
}

uint64_t
virtio_balloon_pages_to_bytes(uint32_t pages)
{
	/* A uint32_t count in 4-KiB units fits in uint64_t. */
	return (uint64_t)pages * VIRTIO_BALLOON_PAGE_BYTES;
}

int
virtio_balloon_bytes_to_pages(uint64_t bytes, uint32_t *pages)
{
	uint64_t count;

	if (pages == NULL || bytes % VIRTIO_BALLOON_PAGE_BYTES != 0)
		return EINVAL;
	count = bytes / VIRTIO_BALLOON_PAGE_BYTES;
	if (count > UINT32_MAX)
		return EOVERFLOW;

	*pages = (uint32_t)count;
	return 0;
}

int
virtio_balloon_config_decode(const uint8_t *p, size_t len,
    struct virtio_balloon_config_metadata *config)
{
	struct virtio_balloon_config_metadata result;

	if (p == NULL || config == NULL || len != VIRTIO_BALLOON_BASE_CONFIG_BYTES)
		return EINVAL;

	memset(&result, 0, sizeof(result));
	result.requested_pages = le32(p);
	result.reported_pages = le32(p + 4);
	result.requested_bytes = virtio_balloon_pages_to_bytes(result.requested_pages);
	result.reported_bytes = virtio_balloon_pages_to_bytes(result.reported_pages);
	/* Both byte values fit in int64_t. Report the difference without
	 * interpreting it as an operation on guest memory.
	 */
	result.difference_bytes = (int64_t)result.requested_bytes -
	    (int64_t)result.reported_bytes;
	*config = result;
	return 0;
}

int
virtio_balloon_statistics_decode(const uint8_t *p, size_t len,
    struct virtio_balloon_statistics *stats)
{
	struct virtio_balloon_statistics result;

	if (stats == NULL || (p == NULL && len != 0) ||
	    len % VIRTIO_BALLOON_STAT_BYTES != 0 ||
	    len / VIRTIO_BALLOON_STAT_BYTES > VIRTIO_BALLOON_STAT_MAX_RECORDS)
		return EINVAL;

	memset(&result, 0, sizeof(result));
	for (size_t offset = 0; offset < len; offset += VIRTIO_BALLOON_STAT_BYTES) {
		uint16_t tag = le16(p + offset);
		uint32_t mask;

		/* Preserve only the basic wire statistics. Unknown optional
		 * record types are not interpreted or exposed as valid.
		 */
		if (tag >= VIRTIO_BALLOON_STAT_BASIC_COUNT)
			continue;
		mask = UINT32_C(1) << tag;
		if (result.valid & mask)
			return EINVAL;
		result.valid |= mask;
		result.value[tag] = le64(p + offset + 2);
	}
	*stats = result;
	return 0;
}

int
virtio_balloon_counter_delta(const struct virtio_balloon_statistics *older,
    const struct virtio_balloon_statistics *newer,
    struct virtio_balloon_counter_delta *delta)
{
	struct virtio_balloon_counter_delta result;

	if (older == NULL || newer == NULL || delta == NULL)
		return EINVAL;

	memset(&result, 0, sizeof(result));
	for (size_t i = 0; i < VIRTIO_BALLOON_COUNTER_COUNT; i++) {
		uint32_t mask = UINT32_C(1) << i;

		if (!(older->valid & newer->valid & mask) ||
		    newer->value[i] < older->value[i])
			continue;
		result.valid |= mask;
		result.value[i] = newer->value[i] - older->value[i];
	}
	*delta = result;
	return 0;
}

int
virtio_balloon_memory_summary(const struct virtio_balloon_statistics *stats,
    struct virtio_balloon_memory_summary *summary)
{
	struct virtio_balloon_memory_summary result;
	const uint32_t total = UINT32_C(1) << VIRTIO_BALLOON_STAT_TOTAL_MEMORY;
	const uint32_t free = UINT32_C(1) << VIRTIO_BALLOON_STAT_FREE_MEMORY;
	const uint32_t available = UINT32_C(1) <<
	    VIRTIO_BALLOON_STAT_AVAILABLE_MEMORY;
	const uint32_t caches = UINT32_C(1) << VIRTIO_BALLOON_STAT_CACHES;

	if (stats == NULL || summary == NULL)
		return EINVAL;

	memset(&result, 0, sizeof(result));
	result.valid = stats->valid & (total | free | available | caches);
	if (result.valid & total)
		result.total_bytes = stats->value[VIRTIO_BALLOON_STAT_TOTAL_MEMORY];
	if (result.valid & free)
		result.free_bytes = stats->value[VIRTIO_BALLOON_STAT_FREE_MEMORY];
	if (result.valid & available)
		result.available_bytes =
		    stats->value[VIRTIO_BALLOON_STAT_AVAILABLE_MEMORY];
	if (result.valid & caches)
		result.cache_bytes = stats->value[VIRTIO_BALLOON_STAT_CACHES];

	/* Only the two supplied, arithmetically comparable quantities
	 * permit this complement. Do not infer the available gauge.
	 */
	if ((result.valid & (total | free)) == (total | free) &&
	    result.free_bytes <= result.total_bytes) {
		result.complement_present = 1;
		result.total_minus_free_bytes = result.total_bytes -
		    result.free_bytes;
	}
	*summary = result;
	return 0;
}
