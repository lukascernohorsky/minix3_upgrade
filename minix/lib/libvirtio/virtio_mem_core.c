/* CPU-only VirtIO memory configuration metadata. MINIX BSD license. */
#include <errno.h>
#include <string.h>

#include "virtio_mem_core.h"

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

int
virtio_mem_config_decode(const uint8_t *p, size_t len, int pxm,
    struct virtio_mem_config_metadata *config)
{
	struct virtio_mem_config_metadata result;

	if (p == NULL || config == NULL || len != VIRTIO_MEM_CONFIG_BYTES ||
	    (pxm != 0 && pxm != 1))
		return EINVAL;

	memset(&result, 0, sizeof(result));
	result.block_size = le64(p);
	if (pxm) {
		result.node_id = le16(p + 8);
		result.node_valid = 1;
	}
	result.region_addr = le64(p + 16);
	result.region_size = le64(p + 24);
	result.usable_size = le64(p + 32);
	result.plugged_size = le64(p + 40);
	result.requested_size = le64(p + 48);
	/* Report exact block counts within a representable region.
	 * A requested size may differ from the currently plugged size;
	 * neither value is a command or a source of memory ownership.
	 */
	if (result.block_size == 0 ||
	    result.region_size > UINT64_MAX - result.region_addr ||
	    result.region_addr % result.block_size != 0 ||
	    result.region_size % result.block_size != 0 ||
	    result.usable_size > result.region_size ||
	    result.plugged_size > result.region_size ||
	    result.requested_size > result.region_size ||
	    result.usable_size % result.block_size != 0 ||
	    result.plugged_size % result.block_size != 0 ||
	    result.requested_size % result.block_size != 0)
		return EINVAL;

	result.region_blocks = result.region_size / result.block_size;
	result.usable_blocks = result.usable_size / result.block_size;
	result.plugged_blocks = result.plugged_size / result.block_size;
	result.requested_blocks = result.requested_size / result.block_size;
	*config = result;
	return 0;
}
