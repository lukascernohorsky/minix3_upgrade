/*
 * CPU-only VirtIO-SCSI configuration and read-only disk metadata helpers.
 * MINIX BSD license. No command construction or device operations.
 */
#ifndef MINIX_LIBVIRTIO_SCSI_CORE_H
#define MINIX_LIBVIRTIO_SCSI_CORE_H

#include <stddef.h>
#include <stdint.h>

#define VIRTIO_SCSI_CONFIG_BYTES 36U
#define VIRTIO_SCSI_INQUIRY_BYTES 36U
#define VIRTIO_SCSI_CAPACITY10_BYTES 8U
#define VIRTIO_SCSI_CAPACITY16_BYTES 32U

struct virtio_scsi_config_metadata {
	uint32_t num_queues, seg_max, max_sectors, cmd_per_lun;
	uint32_t event_info_size, sense_size, cdb_size;
	uint16_t max_channel, max_target;
	uint32_t max_lun;
};

struct virtio_scsi_disk_identity {
	uint8_t version;
	int removable;
	/* Raw SCSI identification bytes, not C strings. */
	uint8_t vendor[8], product[16], revision[4];
};

struct virtio_scsi_disk_capacity {
	uint32_t logical_block_size;
	uint64_t last_lba, block_count, bytes;
};

/*
 * Compare two already decoded capacity descriptions. Order describes
 * the first byte count relative to the second (-1, 0, or 1), with
 * an exact unsigned distance. Equal bytes do not imply equal block
 * count or block size. This is metadata comparison only, not a
 * device identity, media replacement/resize decision or I/O policy.
 * Output is unmodified on failure; caller objects must not overlap.
 */
struct virtio_scsi_capacity_comparison {
	uint64_t distance_bytes;
	int byte_order, equal_block_count, equal_logical_block_size;
};

int virtio_scsi_capacity_compare(const struct virtio_scsi_disk_capacity *,
    const struct virtio_scsi_disk_capacity *,
    struct virtio_scsi_capacity_comparison *);

/*
 * Optional READ CAPACITY(16) geometry metadata. The caller must know
 * the response version defines these fields, and independently establish
 * coherent/completed metadata. Values are reported geometry only, not
 * proof of physical hardware, I/O alignment policy or any disk operation.
 * The logical capacity remains separate; no protection or provisioning
 * interpretation is made. Input and output must not overlap.
 */
struct virtio_scsi_reported_geometry {
	uint32_t logical_blocks_per_physical;
	uint64_t physical_block_bytes;
	uint16_t lowest_aligned_lba;
	uint64_t lowest_aligned_byte;
};

int virtio_scsi_capacity16_geometry_decode(const uint8_t *, size_t,
    struct virtio_scsi_reported_geometry *);

/*
 * Display-only text from an already decoded identity. SCSI fields
 * are fixed-width, space padded. Keep interior spaces, trim trailing
 * spaces, represent bytes outside printable ASCII by '?', terminate
 * each string. Do not treat these labels as unique device identity,
 * access authority or filesystem/device names.
 */
struct virtio_scsi_disk_labels {
	char vendor[9], product[17], revision[5];
};

int virtio_scsi_identity_labels(const struct virtio_scsi_disk_identity *,
    struct virtio_scsi_disk_labels *);

/*
 * Decode an already copied modern VirtIO (little-endian) configuration
 * snapshot or completed SCSI metadata (big-endian).
 *
 * Caller must establish device ownership, verified snapshot/completion,
 * supported features and transport validity independently. These helpers
 * do not allocate queues, issue commands or admit I/O. Only standard
 * direct-access INQUIRY and READ CAPACITY metadata are supported.
 * Capacity10's sentinel returns EOVERFLOW, requiring the caller to choose
 * a supported next step; no command is issued here. Only publish output
 * on successful decoding. Input and output must not overlap.
 */
int virtio_scsi_config_decode(const uint8_t *, size_t,
    struct virtio_scsi_config_metadata *);
int virtio_scsi_inquiry_decode(const uint8_t *, size_t,
    struct virtio_scsi_disk_identity *);
int virtio_scsi_capacity10_decode(const uint8_t *, size_t,
    struct virtio_scsi_disk_capacity *);
int virtio_scsi_capacity16_decode(const uint8_t *, size_t,
    struct virtio_scsi_disk_capacity *);

#endif
