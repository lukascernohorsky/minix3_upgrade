/*
 * CPU-only modern VirtIO input capability/configuration helpers.
 * MINIX BSD license. No transport operations or input event publication.
 */
#ifndef MINIX_LIBVIRTIO_INPUT_CORE_H
#define MINIX_LIBVIRTIO_INPUT_CORE_H

#include <stddef.h>
#include <stdint.h>

#define VIRTIO_INPUT_CONFIG_BYTES 136U
#define VIRTIO_INPUT_PAYLOAD_MAX 128U
#define VIRTIO_INPUT_NAME_SELECT 0x01U
#define VIRTIO_INPUT_ID_SELECT 0x03U
#define VIRTIO_INPUT_PROP_SELECT 0x10U
#define VIRTIO_INPUT_BITS_SELECT 0x11U
#define VIRTIO_INPUT_ABS_SELECT 0x12U

struct virtio_input_name {
	size_t length;
	/* Raw metadata bytes, not a C string. */
	uint8_t bytes[VIRTIO_INPUT_PAYLOAD_MAX];
};

struct virtio_input_ids {
	uint16_t bus, vendor, product, version;
};

struct virtio_input_bitmap {
	uint8_t select, subselect;
	size_t length;
	uint8_t bytes[VIRTIO_INPUT_PAYLOAD_MAX];
};

struct virtio_input_axis {
	int32_t minimum, maximum;
	uint32_t fuzz, flat, resolution;
};

/*
 * Project a hypothetical numeric coordinate from a non-degenerate
 * absolute-axis interval into inclusive indices [0, extent - 1].
 * The endpoints map exactly and intermediate fractions round down.
 * This is only metadata arithmetic; no event read/delivery, pointer
 * movement, axis calibration setting or display association.
 * Output is unmodified on error. Caller objects must not overlap.
 */
int virtio_input_axis_project(const struct virtio_input_axis *, int32_t,
    uint32_t, uint32_t *);

/* Inclusive source coordinate bucket for a logical index. ENOENT means
 * no integer coordinate projects to that index; output is unchanged. */
struct virtio_input_axis_bucket {
	int32_t minimum, maximum;
};
int virtio_input_axis_bucket(const struct virtio_input_axis *, uint32_t,
    uint32_t, struct virtio_input_axis_bucket *);

/*
 * Decode an independently obtained coherent 136-byte configuration
 * snapshot. The caller must select and identify the correct device and
 * requested selector (and verify transport/configuration coherency).
 * These helpers never write selection registers or handle input events.
 * Input and output must not overlap. Publish output only on success.
 */
int virtio_input_name_decode(const uint8_t *, size_t,
    struct virtio_input_name *);
int virtio_input_ids_decode(const uint8_t *, size_t,
    struct virtio_input_ids *);
int virtio_input_bitmap_decode(const uint8_t *, size_t, uint8_t, uint8_t,
    struct virtio_input_bitmap *);
int virtio_input_bitmap_has(const struct virtio_input_bitmap *, unsigned);
int virtio_input_axis_decode(const uint8_t *, size_t, uint8_t,
    struct virtio_input_axis *);

#endif
