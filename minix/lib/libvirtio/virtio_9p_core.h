/*
 * CPU-only 9P2000.L version and read-only metadata wire helpers.
 * MINIX BSD license. No transport, filesystem or device operations.
 */
#ifndef MINIX_LIBVIRTIO_9P_CORE_H
#define MINIX_LIBVIRTIO_9P_CORE_H

#include <stddef.h>
#include <stdint.h>

#define VIRTIO_9P_MSIZE_MIN 4096U
#define VIRTIO_9P_MSIZE_MAX 65536U
#define VIRTIO_9P_VERSION_BYTES 21U
#define VIRTIO_9P_GETATTR_REQUEST_BYTES 19U
#define VIRTIO_9P_GETATTR_REPLY_BYTES 160U
#define VIRTIO_9P_NOTAG UINT16_MAX
#define VIRTIO_9P_NOFID UINT32_MAX

/* Fixed read-only metadata subset; absent fields remain zero. */
#define VIRTIO_9P_STAT_MODE UINT64_C(0x001)
#define VIRTIO_9P_STAT_NLINK UINT64_C(0x002)
#define VIRTIO_9P_STAT_UID UINT64_C(0x004)
#define VIRTIO_9P_STAT_GID UINT64_C(0x008)
#define VIRTIO_9P_STAT_INO UINT64_C(0x100)
#define VIRTIO_9P_STAT_SIZE UINT64_C(0x200)
#define VIRTIO_9P_STAT_BLOCKS UINT64_C(0x400)
#define VIRTIO_9P_METADATA_MASK UINT64_C(0x70f)

struct virtio_9p_metadata {
	uint64_t valid;
	uint8_t qid_type;
	uint32_t qid_version;
	uint64_t qid_path;
	uint32_t mode, uid, gid;
	uint64_t nlink, size, blksize, blocks;
};

/*
 * Optional time metadata from an already supplied 9P2000.L reply.
 * Separate from the existing fixed request mask, which is not changed.
 * Raw 64-bit seconds are preserved and the nanosecond fraction is
 * checked. Do not convert to native time_t, infer clock trust,
 * update a file, or request any data.
 */
#define VIRTIO_9P_TIME_ACCESS UINT64_C(0x020)
#define VIRTIO_9P_TIME_MODIFY UINT64_C(0x040)
#define VIRTIO_9P_TIME_CHANGE UINT64_C(0x080)
#define VIRTIO_9P_TIME_BIRTH UINT64_C(0x800)

struct virtio_9p_timestamp {
	uint64_t seconds_wire;
	uint32_t nanoseconds;
};

struct virtio_9p_time_metadata {
	uint64_t valid;
	struct virtio_9p_timestamp access, modify, change, birth;
};

int virtio_9p_getattr_times_reply(const uint8_t *, size_t, uint32_t,
    uint16_t, struct virtio_9p_time_metadata *);

/*
 * Display-only summary of already decoded 9P2000.L metadata.
 * File kind is a descriptive translation of the Linux wire type bits,
 * not a native mode_t, permission, path, object identity or access right.
 * Unknown/other kinds are not interpreted as files. Size is preserved
 * as a reported byte quantity, not proof of available data.
 */
enum virtio_9p_file_kind {
	VIRTIO_9P_KIND_UNKNOWN = 0,
	VIRTIO_9P_KIND_REGULAR,
	VIRTIO_9P_KIND_DIRECTORY,
	VIRTIO_9P_KIND_SYMLINK,
	VIRTIO_9P_KIND_OTHER
};

struct virtio_9p_file_summary {
	enum virtio_9p_file_kind kind;
	int mode_present, size_present;
	uint64_t reported_size;
};

int virtio_9p_metadata_summary(const struct virtio_9p_metadata *,
    struct virtio_9p_file_summary *);

/*
 * Codec only. The caller must enforce exported-root ownership and
 * authorized fid/tag identity and own the session/transport lifecycle.
 * There are no attach, walk, open, read, write, or mutation operations.
 *
 * Decoders publish output only on success, never cast a wire frame to a
 * native struct, and do not translate server errors or metadata into
 * native OS values. Pass only independently completed CPU byte buffers.
 * Output pointers and wire buffers must not overlap.
 */
int virtio_9p_version_request(uint8_t *, size_t, uint32_t, size_t *);
int virtio_9p_version_reply(const uint8_t *, size_t, uint32_t, uint32_t *);
int virtio_9p_getattr_request(uint8_t *, size_t, uint32_t, uint16_t,
    uint32_t, size_t *);
int virtio_9p_getattr_reply(const uint8_t *, size_t, uint32_t, uint16_t,
    struct virtio_9p_metadata *);

#endif
