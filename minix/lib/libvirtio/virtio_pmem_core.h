/*
 * CPU-only VirtIO persistent-memory configuration metadata.
 * MINIX BSD license. No guest memory or device operations.
 */
#ifndef MINIX_LIBVIRTIO_PMEM_CORE_H
#define MINIX_LIBVIRTIO_PMEM_CORE_H

#include <stddef.h>
#include <stdint.h>

#define VIRTIO_PMEM_CONFIG_BYTES 16U

struct virtio_pmem_config_metadata {
	uint64_t region_start, region_size, region_end;
};

/*
 * Decode an already coherent modern little-endian configuration.
 * Shared-region mode is intentionally unsupported (ENOTSUP); the
 * caller must independently know whether that feature was negotiated.
 * The end is exclusive and all three fields are numeric metadata,
 * not memory addresses to dereference or instructions to map memory.
 * No mapping, flush, device or persistent storage operation.
 * Output is unmodified on failure; caller objects must not overlap.
 */
int virtio_pmem_config_decode(const uint8_t *, size_t, int,
    struct virtio_pmem_config_metadata *);

#endif
