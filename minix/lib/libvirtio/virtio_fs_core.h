/*
 * CPU-only modern VirtIO-fs configuration and FUSE INIT metadata.
 * MINIX BSD license. No filesystem, transport or device operations.
 */
#ifndef MINIX_LIBVIRTIO_FS_CORE_H
#define MINIX_LIBVIRTIO_FS_CORE_H

#include <stddef.h>
#include <stdint.h>

#define VIRTIO_FS_TAG_BYTES 36U
#define VIRTIO_FS_CONFIG_BYTES 40U
#define VIRTIO_FS_INIT_REPLY_BYTES 80U
#define VIRTIO_FS_FUSE_MAJOR 7U
#define VIRTIO_FS_FUSE_MIN_MINOR 23U
#define VIRTIO_FS_FUSE_MAX_MINOR 41U

struct virtio_fs_config_metadata {
	size_t tag_length;
	/* Raw tag bytes, not a path or necessarily a C string. */
	uint8_t tag[VIRTIO_FS_TAG_BYTES];
	uint32_t num_request_queues;
};

struct virtio_fs_init_metadata {
	uint64_t unique;
	uint32_t major, minor;
	uint32_t max_readahead, flags, flags2;
	uint16_t max_background, congestion_threshold;
	uint32_t max_write, time_gran;
};

/*
 * Decode an independently obtained coherent modern configuration
 * snapshot or a completed full-length FUSE 7.23-7.41 INIT response
 * on little-endian x86. The caller must establish origin, transport
 * completion, associated operation and expected request identity.
 * Limits/flags are raw metadata, not approved feature selection,
 * allocation bounds or access authorization. No path, session,
 * mount, file operation, queue, DAX or device processing. Output
 * published only on success; input and output must not overlap.
 */
int virtio_fs_config_decode(const uint8_t *, size_t,
    struct virtio_fs_config_metadata *);
int virtio_fs_init_decode(const uint8_t *, size_t, uint64_t,
    struct virtio_fs_init_metadata *);

/* Select the lower supported minor, with no optional protocol flags. */
int virtio_fs_init_negotiate(const uint8_t *, size_t, uint64_t,
    uint32_t, uint32_t *);

#endif
