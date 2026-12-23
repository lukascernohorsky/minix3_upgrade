/* CPU-only VirtIO-SCSI disk metadata helpers. MINIX BSD license. */
#include <errno.h>
#include <string.h>

#include "virtio_scsi_core.h"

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

static uint32_t
be32(const uint8_t *p)
{
	return (uint32_t)p[0] << 24 | (uint32_t)p[1] << 16 |
	    (uint32_t)p[2] << 8 | (uint32_t)p[3];
}

static uint64_t
be64(const uint8_t *p)
{
	return (uint64_t)be32(p) << 32 | (uint64_t)be32(p + 4);
}

int
virtio_scsi_config_decode(const uint8_t *p, size_t len,
    struct virtio_scsi_config_metadata *config)
{
	struct virtio_scsi_config_metadata result;

	if (p == NULL || config == NULL || len != VIRTIO_SCSI_CONFIG_BYTES)
		return EINVAL;

	/* The modern device configuration's ten fields. Wire data is
	 * not cast to a packed struct or used as allocation sizes.
	 */
	memset(&result, 0, sizeof(result));
	result.num_queues = le32(p);
	result.seg_max = le32(p + 4);
	result.max_sectors = le32(p + 8);
	result.cmd_per_lun = le32(p + 12);
	result.event_info_size = le32(p + 16);
	result.sense_size = le32(p + 20);
	result.cdb_size = le32(p + 24);
	result.max_channel = le16(p + 28);
	result.max_target = le16(p + 30);
	result.max_lun = le32(p + 32);
	if (result.num_queues == 0)
		return EINVAL;

	*config = result;
	return 0;
}

int
virtio_scsi_inquiry_decode(const uint8_t *p, size_t len,
    struct virtio_scsi_disk_identity *identity)
{
	struct virtio_scsi_disk_identity result;

	if (p == NULL || identity == NULL || len != VIRTIO_SCSI_INQUIRY_BYTES)
		return EINVAL;
	/* Standard inquiry header: qualifier present and direct-access
	 * device type. Other types are outside this helper's scope.
	 */
	if (p[0] != 0)
		return ENOTSUP;
	if (p[4] < VIRTIO_SCSI_INQUIRY_BYTES - 5)
		return EINVAL;

	memset(&result, 0, sizeof(result));
	result.version = p[2];
	result.removable = (p[1] & 0x80) != 0;
	memcpy(result.vendor, p + 8, sizeof(result.vendor));
	memcpy(result.product, p + 16, sizeof(result.product));
	memcpy(result.revision, p + 32, sizeof(result.revision));
	*identity = result;
	return 0;
}

static int
capacity(uint64_t last_lba, uint32_t block_size,
    struct virtio_scsi_disk_capacity *out)
{
	struct virtio_scsi_disk_capacity result;

	if (block_size == 0)
		return EINVAL;
	if (last_lba == UINT64_MAX ||
	    last_lba + 1 > UINT64_MAX / block_size)
		return EOVERFLOW;

	memset(&result, 0, sizeof(result));
	result.logical_block_size = block_size;
	result.last_lba = last_lba;
	result.block_count = last_lba + 1;
	result.bytes = result.block_count * block_size;
	*out = result;
	return 0;
}

int
virtio_scsi_capacity10_decode(const uint8_t *p, size_t len,
    struct virtio_scsi_disk_capacity *out)
{
	uint32_t last_lba;

	if (p == NULL || out == NULL || len != VIRTIO_SCSI_CAPACITY10_BYTES)
		return EINVAL;
	last_lba = be32(p);
	if (last_lba == UINT32_MAX)
		return EOVERFLOW;
	return capacity(last_lba, be32(p + 4), out);
}

int
virtio_scsi_capacity16_decode(const uint8_t *p, size_t len,
    struct virtio_scsi_disk_capacity *out)
{
	if (p == NULL || out == NULL || len != VIRTIO_SCSI_CAPACITY16_BYTES)
		return EINVAL;
	/* Optional reported geometry is decoded separately. This
	 * logical capacity helper makes no physical-sector claim.
	 */
	return capacity(be64(p), be32(p + 8), out);
}

static void
label_copy(char *dest, const uint8_t *source, size_t count)
{
	while (count != 0 && source[count - 1] == ' ')
		count--;

	for (size_t i = 0; i < count; i++) {
		uint8_t value = source[i];

		dest[i] = value >= 0x20 && value <= 0x7e ? (char)value : '?';
	}
	dest[count] = '\0';
}

int
virtio_scsi_identity_labels(const struct virtio_scsi_disk_identity *identity,
    struct virtio_scsi_disk_labels *labels)
{
	struct virtio_scsi_disk_labels result;

	if (identity == NULL || labels == NULL)
		return EINVAL;

	memset(&result, 0, sizeof(result));
	label_copy(result.vendor, identity->vendor, sizeof(identity->vendor));
	label_copy(result.product, identity->product, sizeof(identity->product));
	label_copy(result.revision, identity->revision, sizeof(identity->revision));
	*labels = result;
	return 0;
}

int
virtio_scsi_capacity16_geometry_decode(const uint8_t *p, size_t len,
    struct virtio_scsi_reported_geometry *geometry)
{
	struct virtio_scsi_disk_capacity cap;
	struct virtio_scsi_reported_geometry result;
	int r;

	if (geometry == NULL)
		return EINVAL;
	r = virtio_scsi_capacity16_decode(p, len, &cap);
	if (r != 0)
		return r;

	/* Exponent and lowest aligned LBA are independent of protection
	 * and provisioning flags. Both products fit in uint64_t using
	 * the reported uint32_t logical block length.
	 */
	memset(&result, 0, sizeof(result));
	result.logical_blocks_per_physical = UINT32_C(1) << (p[13] & 0x0f);
	result.physical_block_bytes = (uint64_t)cap.logical_block_size *
	    result.logical_blocks_per_physical;
	result.lowest_aligned_lba = (uint16_t)((uint16_t)(p[14] & 0x3f) << 8 |
	    (uint16_t)p[15]);
	result.lowest_aligned_byte = (uint64_t)cap.logical_block_size *
	    result.lowest_aligned_lba;
	*geometry = result;
	return 0;
}

int
virtio_scsi_capacity_compare(const struct virtio_scsi_disk_capacity *a,
    const struct virtio_scsi_disk_capacity *b,
    struct virtio_scsi_capacity_comparison *comparison)
{
	struct virtio_scsi_capacity_comparison result;

	if (a == NULL || b == NULL || comparison == NULL)
		return EINVAL;

	memset(&result, 0, sizeof(result));
	if (a->bytes < b->bytes) {
		result.byte_order = -1;
		result.distance_bytes = b->bytes - a->bytes;
	} else if (a->bytes > b->bytes) {
		result.byte_order = 1;
		result.distance_bytes = a->bytes - b->bytes;
	}
	result.equal_block_count = a->block_count == b->block_count;
	result.equal_logical_block_size =
	    a->logical_block_size == b->logical_block_size;
	*comparison = result;
	return 0;
}
