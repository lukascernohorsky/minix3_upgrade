/* CPU-only 9P2000.L metadata wire helpers. MINIX BSD license. */
#include <errno.h>
#include <string.h>

#include "virtio_9p_core.h"

/* Wire message IDs and fixed-width layout agree with the 9P2000.L
 * protocol implemented by QEMU v10.2.0 and Linux v6.12.
 */
enum {
	P9_TGETATTR = 24,
	P9_RGETATTR = 25,
	P9_TVERSION = 100,
	P9_RVERSION = 101
};

static const uint8_t version[] = { '9','P','2','0','0','0','.','L' };

static int
msize_ok(uint32_t msize)
{
	return msize >= VIRTIO_9P_MSIZE_MIN && msize <= VIRTIO_9P_MSIZE_MAX;
}

static uint16_t
get16(const uint8_t *p)
{
	return (uint16_t)p[0] | (uint16_t)p[1] << 8;
}

static uint32_t
get32(const uint8_t *p)
{
	return (uint32_t)p[0] | (uint32_t)p[1] << 8 |
	    (uint32_t)p[2] << 16 | (uint32_t)p[3] << 24;
}

static uint64_t
get64(const uint8_t *p)
{
	return (uint64_t)get32(p) | (uint64_t)get32(p + 4) << 32;
}

static void
put16(uint8_t *p, uint16_t v)
{
	p[0] = (uint8_t)v;
	p[1] = (uint8_t)(v >> 8);
}

static void
put32(uint8_t *p, uint32_t v)
{
	put16(p, (uint16_t)v);
	put16(p + 2, (uint16_t)(v >> 16));
}

static void
put64(uint8_t *p, uint64_t v)
{
	put32(p, (uint32_t)v);
	put32(p + 4, (uint32_t)(v >> 32));
}

static void
header(uint8_t *p, uint32_t size, uint8_t id, uint16_t tag)
{
	put32(p, size);
	p[4] = id;
	put16(p + 5, tag);
}

static int
reply_header(const uint8_t *p, size_t len, uint32_t msize,
    uint8_t id, uint16_t tag)
{
	return len >= 7 && len <= msize && get32(p) == len &&
	    p[4] == id && get16(p + 5) == tag;
}

int
virtio_9p_version_request(uint8_t *p, size_t capacity, uint32_t offered,
    size_t *written)
{
	if (written == NULL)
		return EINVAL;
	*written = 0;
	if (p == NULL || !msize_ok(offered))
		return EINVAL;
	if (capacity < VIRTIO_9P_VERSION_BYTES)
		return ENOSPC;

	header(p, VIRTIO_9P_VERSION_BYTES, P9_TVERSION, VIRTIO_9P_NOTAG);
	put32(p + 7, offered);
	put16(p + 11, sizeof(version));
	memcpy(p + 13, version, sizeof(version));
	*written = VIRTIO_9P_VERSION_BYTES;
	return 0;
}

int
virtio_9p_version_reply(const uint8_t *p, size_t len, uint32_t offered,
    uint32_t *negotiated)
{
	uint32_t msize;
	size_t verslen;

	if (p == NULL || negotiated == NULL || !msize_ok(offered))
		return EINVAL;
	if (len < 13 || !reply_header(p, len, offered, P9_RVERSION,
	    VIRTIO_9P_NOTAG))
		return EPROTO;
	verslen = get16(p + 11);
	if (verslen != len - 13)
		return EPROTO;
	if (verslen != sizeof(version) || memcmp(p + 13, version, sizeof(version)))
		return ENOTSUP;
	msize = get32(p + 7);
	if (!msize_ok(msize) || msize > offered)
		return EPROTO;

	*negotiated = msize;
	return 0;
}

int
virtio_9p_getattr_request(uint8_t *p, size_t capacity, uint32_t msize,
    uint16_t tag, uint32_t fid, size_t *written)
{
	if (written == NULL)
		return EINVAL;
	*written = 0;
	if (p == NULL || !msize_ok(msize) || tag == VIRTIO_9P_NOTAG ||
	    fid == VIRTIO_9P_NOFID)
		return EINVAL;
	if (capacity < VIRTIO_9P_GETATTR_REQUEST_BYTES)
		return ENOSPC;
	header(p, VIRTIO_9P_GETATTR_REQUEST_BYTES, P9_TGETATTR, tag);
	put32(p + 7, fid);
	put64(p + 11, VIRTIO_9P_METADATA_MASK);
	*written = VIRTIO_9P_GETATTR_REQUEST_BYTES;
	return 0;
}

int
virtio_9p_getattr_reply(const uint8_t *p, size_t len, uint32_t msize,
    uint16_t tag, struct virtio_9p_metadata *metadata)
{
	struct virtio_9p_metadata result;

	if (p == NULL || metadata == NULL || !msize_ok(msize) ||
	    tag == VIRTIO_9P_NOTAG)
		return EINVAL;
	if (len != VIRTIO_9P_GETATTR_REPLY_BYTES ||
	    !reply_header(p, len, msize, P9_RGETATTR, tag))
		return EPROTO;

	memset(&result, 0, sizeof(result));
	/* The server may report more fields than requested. Publish only
	 * this codec's supported subset, leaving absent fields zero.
	 */
	result.valid = get64(p + 7) & VIRTIO_9P_METADATA_MASK;
	result.qid_type = p[15];
	result.qid_version = get32(p + 16);
	result.qid_path = get64(p + 20);
	if (result.valid & VIRTIO_9P_STAT_MODE)
		result.mode = get32(p + 28);
	if (result.valid & VIRTIO_9P_STAT_UID)
		result.uid = get32(p + 32);
	if (result.valid & VIRTIO_9P_STAT_GID)
		result.gid = get32(p + 36);
	if (result.valid & VIRTIO_9P_STAT_NLINK)
		result.nlink = get64(p + 40);
	if (result.valid & VIRTIO_9P_STAT_SIZE)
		result.size = get64(p + 56);
	if (result.valid & VIRTIO_9P_STAT_BLOCKS) {
		result.blksize = get64(p + 64);
		result.blocks = get64(p + 72);
	}
	*metadata = result;
	return 0;
}

int
virtio_9p_metadata_summary(const struct virtio_9p_metadata *metadata,
    struct virtio_9p_file_summary *summary)
{
	struct virtio_9p_file_summary result;

	if (metadata == NULL || summary == NULL)
		return EINVAL;

	memset(&result, 0, sizeof(result));
	if (metadata->valid & VIRTIO_9P_STAT_MODE) {
		result.mode_present = 1;
		/* Linux wire type values; never use native mode_t constants. */
		switch (metadata->mode & UINT32_C(00170000)) {
		case UINT32_C(0100000):
			result.kind = VIRTIO_9P_KIND_REGULAR;
			break;
		case UINT32_C(0040000):
			result.kind = VIRTIO_9P_KIND_DIRECTORY;
			break;
		case UINT32_C(0120000):
			result.kind = VIRTIO_9P_KIND_SYMLINK;
			break;
		default:
			result.kind = VIRTIO_9P_KIND_OTHER;
			break;
		}
	}
	if (metadata->valid & VIRTIO_9P_STAT_SIZE) {
		result.size_present = 1;
		result.reported_size = metadata->size;
	}
	*summary = result;
	return 0;
}

static int
timestamp_decode(const uint8_t *p, struct virtio_9p_timestamp *timestamp)
{
	uint64_t nanos = get64(p + 8);

	if (nanos >= UINT64_C(1000000000))
		return EPROTO;

	timestamp->seconds_wire = get64(p);
	timestamp->nanoseconds = (uint32_t)nanos;
	return 0;
}

int
virtio_9p_getattr_times_reply(const uint8_t *p, size_t len, uint32_t msize,
    uint16_t tag, struct virtio_9p_time_metadata *times)
{
	struct virtio_9p_time_metadata result;

	if (p == NULL || times == NULL || !msize_ok(msize) ||
	    tag == VIRTIO_9P_NOTAG)
		return EINVAL;
	if (len != VIRTIO_9P_GETATTR_REPLY_BYTES ||
	    !reply_header(p, len, msize, P9_RGETATTR, tag))
		return EPROTO;

	memset(&result, 0, sizeof(result));
	result.valid = get64(p + 7) & (VIRTIO_9P_TIME_ACCESS |
	    VIRTIO_9P_TIME_MODIFY | VIRTIO_9P_TIME_CHANGE | VIRTIO_9P_TIME_BIRTH);
	if ((result.valid & VIRTIO_9P_TIME_ACCESS) &&
	    timestamp_decode(p + 80, &result.access) != 0)
		return EPROTO;
	if ((result.valid & VIRTIO_9P_TIME_MODIFY) &&
	    timestamp_decode(p + 96, &result.modify) != 0)
		return EPROTO;
	if ((result.valid & VIRTIO_9P_TIME_CHANGE) &&
	    timestamp_decode(p + 112, &result.change) != 0)
		return EPROTO;
	if ((result.valid & VIRTIO_9P_TIME_BIRTH) &&
	    timestamp_decode(p + 128, &result.birth) != 0)
		return EPROTO;

	*times = result;
	return 0;
}
