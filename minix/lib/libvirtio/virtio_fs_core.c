/* CPU-only VirtIO-fs/FUSE initialization metadata. MINIX BSD license. */
#include <errno.h>
#include <string.h>

#include "virtio_fs_core.h"

#define FUSE_INIT_EXT_FLAG (UINT32_C(1) << 30)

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
virtio_fs_config_decode(const uint8_t *p, size_t len,
    struct virtio_fs_config_metadata *config)
{
	struct virtio_fs_config_metadata result;

	if (p == NULL || config == NULL || len != VIRTIO_FS_CONFIG_BYTES)
		return EINVAL;

	memset(&result, 0, sizeof(result));
	/* The filesystem tag is a fixed-width, NUL-padded byte field.
	 * Do not interpret it as a pathname or as unbounded text.
	 */
	while (result.tag_length < VIRTIO_FS_TAG_BYTES && p[result.tag_length])
		result.tag_length++;
	if (result.tag_length == 0)
		return EINVAL;
	for (size_t i = result.tag_length; i < VIRTIO_FS_TAG_BYTES; i++) {
		if (p[i] != 0)
			return EINVAL;
	}
	memcpy(result.tag, p, result.tag_length);
	result.num_request_queues = le32(p + VIRTIO_FS_TAG_BYTES);
	if (result.num_request_queues == 0)
		return EINVAL;

	*config = result;
	return 0;
}

int
virtio_fs_init_decode(const uint8_t *p, size_t len, uint64_t unique,
    struct virtio_fs_init_metadata *metadata)
{
	struct virtio_fs_init_metadata result;

	if (p == NULL || metadata == NULL || unique == 0)
		return EINVAL;
	/* Only the full success response is supported. Older compatibility
	 * lengths, retries, notifications and error translation are not
	 * within this CPU-only metadata preparation stage.
	 */
	if (len != VIRTIO_FS_INIT_REPLY_BYTES || le32(p) != len ||
	    le32(p + 4) != 0 || le64(p + 8) != unique)
		return EPROTO;

	memset(&result, 0, sizeof(result));
	result.unique = le64(p + 8);
	result.major = le32(p + 16);
	result.minor = le32(p + 20);
	if (result.major != VIRTIO_FS_FUSE_MAJOR ||
	    result.minor < VIRTIO_FS_FUSE_MIN_MINOR ||
	    result.minor > VIRTIO_FS_FUSE_MAX_MINOR)
		return ENOTSUP;

	result.max_readahead = le32(p + 24);
	result.flags = le32(p + 28);
	result.max_background = le16(p + 32);
	result.congestion_threshold = le16(p + 34);
	result.max_write = le32(p + 36);
	result.time_gran = le32(p + 40);
	/* Extended flags were added in FUSE 7.36. Reserved or
	 * unnegotiated flag fields in older responses are not exposed.
	 */
	if (result.minor >= 36 && (result.flags & FUSE_INIT_EXT_FLAG))
		result.flags2 = le32(p + 48);

	*metadata = result;
	return 0;
}

int
virtio_fs_init_negotiate(const uint8_t *p, size_t len, uint64_t unique,
    uint32_t client_minor, uint32_t *negotiated)
{
	struct virtio_fs_init_metadata info;
	int r;

	if (negotiated == NULL ||
	    client_minor < VIRTIO_FS_FUSE_MIN_MINOR ||
	    client_minor > VIRTIO_FS_FUSE_MAX_MINOR)
		return EINVAL;
	if ((r = virtio_fs_init_decode(p, len, unique, &info)) != 0)
		return r;
	/* Both peers advertise their maximum, then use the smaller minor.
	 * This client requested no optional flags; do not activate any. */
	if (info.flags || info.flags2)
		return EPROTO;

	*negotiated = info.minor < client_minor ? info.minor : client_minor;
	return 0;
}
