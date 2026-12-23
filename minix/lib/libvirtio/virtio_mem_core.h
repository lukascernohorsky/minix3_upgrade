/*
 * CPU-only modern VirtIO memory configuration metadata.
 * MINIX BSD license. No guest memory or device operations.
 */
#ifndef MINIX_LIBVIRTIO_MEM_CORE_H
#define MINIX_LIBVIRTIO_MEM_CORE_H

#include <stddef.h>
#include <stdint.h>

#define VIRTIO_MEM_CONFIG_BYTES 56U

struct virtio_mem_config_metadata {
	uint64_t block_size, region_addr, region_size;
	uint64_t usable_size, plugged_size, requested_size;
	uint64_t region_blocks, usable_blocks, plugged_blocks, requested_blocks;
	uint16_t node_id;
	int node_valid;
};

/*
 * Decode an independently obtained coherent modern little-endian config
 * snapshot. node_id is metadata only if the caller independently knows
 * the ACPI PXM feature is present. Retain all values as 64-bit numbers;
 * region address is not a process pointer. Report sizes and exact block
 * counts, not a memory plug/unplug plan or ownership determination.
 * No request construction, address mapping, allocation, release, memory
 * inspection, feature negotiation, VM/RS or transport operation.
 * Publish output only on success; input and output must not overlap.
 */
int virtio_mem_config_decode(const uint8_t *, size_t, int,
    struct virtio_mem_config_metadata *);

#endif
