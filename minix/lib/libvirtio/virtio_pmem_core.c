/* CPU-only VirtIO persistent-memory configuration. MINIX BSD license. */
#include <errno.h>

#include "virtio_pmem_core.h"

static uint64_t
le64(const uint8_t *p)
{
	uint64_t value = 0;

	for (unsigned i = 0; i < 8; i++)
		value |= (uint64_t)p[i] << (8U * i);
	return value;
}

int
virtio_pmem_config_decode(const uint8_t *p, size_t len, int shared_region,
    struct virtio_pmem_config_metadata *config)
{
	struct virtio_pmem_config_metadata result;

	if (config == NULL || (shared_region != 0 && shared_region != 1))
		return EINVAL;
	if (shared_region)
		return ENOTSUP;
	if (p == NULL || len != VIRTIO_PMEM_CONFIG_BYTES)
		return EINVAL;

	result.region_start = le64(p);
	result.region_size = le64(p + 8);
	if (result.region_size == 0 ||
	    result.region_size > UINT64_MAX - result.region_start)
		return EINVAL;
	result.region_end = result.region_start + result.region_size;
	*config = result;
	return 0;
}
