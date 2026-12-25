/* CPU-only VirtIO input configuration helpers. MINIX BSD license. */
#include <errno.h>
#include <string.h>

#include "virtio_input_core.h"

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

static int32_t
signed_le32(const uint8_t *p)
{
	uint32_t value = le32(p);

	if (value <= INT32_MAX)
		return (int32_t)value;
	/* Convert wire two's-complement without an out-of-range signed cast. */
	return -1 - (int32_t)(UINT32_MAX - value);
}

static int
snapshot(const uint8_t *p, size_t len, uint8_t select, uint8_t subselect,
    size_t *payload_len)
{
	if (p == NULL || len != VIRTIO_INPUT_CONFIG_BYTES ||
	    p[0] != select || p[1] != subselect ||
	    p[2] > VIRTIO_INPUT_PAYLOAD_MAX)
		return EINVAL;

	*payload_len = p[2];
	return 0;
}

int
virtio_input_name_decode(const uint8_t *p, size_t len,
    struct virtio_input_name *name)
{
	struct virtio_input_name result;
	size_t size;
	int r;

	if (name == NULL)
		return EINVAL;
	r = snapshot(p, len, VIRTIO_INPUT_NAME_SELECT, 0, &size);
	if (r != 0)
		return r;

	memset(&result, 0, sizeof(result));
	result.length = size;
	memcpy(result.bytes, p + 8, size);
	*name = result;
	return 0;
}

int
virtio_input_ids_decode(const uint8_t *p, size_t len,
    struct virtio_input_ids *ids)
{
	struct virtio_input_ids result;
	size_t size;
	int r;

	if (ids == NULL)
		return EINVAL;
	r = snapshot(p, len, VIRTIO_INPUT_ID_SELECT, 0, &size);
	if (r != 0)
		return r;
	if (size != 8)
		return ENOTSUP;

	result.bus = le16(p + 8);
	result.vendor = le16(p + 10);
	result.product = le16(p + 12);
	result.version = le16(p + 14);
	*ids = result;
	return 0;
}

int
virtio_input_bitmap_decode(const uint8_t *p, size_t len, uint8_t select,
    uint8_t subselect, struct virtio_input_bitmap *bitmap)
{
	struct virtio_input_bitmap result;
	size_t size;
	int r;

	if (bitmap == NULL ||
	    !((select == VIRTIO_INPUT_PROP_SELECT && subselect == 0) ||
	    select == VIRTIO_INPUT_BITS_SELECT))
		return EINVAL;
	r = snapshot(p, len, select, subselect, &size);
	if (r != 0)
		return r;

	memset(&result, 0, sizeof(result));
	result.select = select;
	result.subselect = subselect;
	result.length = size;
	memcpy(result.bytes, p + 8, size);
	*bitmap = result;
	return 0;
}

int
virtio_input_bitmap_has(const struct virtio_input_bitmap *bitmap, unsigned bit)
{
	size_t index = bit / 8;

	if (bitmap == NULL || index >= bitmap->length ||
	    index >= sizeof(bitmap->bytes))
		return 0;
	return (bitmap->bytes[index] & (1U << (bit % 8))) != 0;
}

int
virtio_input_axis_decode(const uint8_t *p, size_t len, uint8_t axis,
    struct virtio_input_axis *info)
{
	struct virtio_input_axis result;
	size_t size;
	int r;

	if (info == NULL)
		return EINVAL;
	r = snapshot(p, len, VIRTIO_INPUT_ABS_SELECT, axis, &size);
	if (r != 0)
		return r;
	if (size != 20)
		return ENOTSUP;

	result.minimum = signed_le32(p + 8);
	result.maximum = signed_le32(p + 12);
	result.fuzz = le32(p + 16);
	result.flat = le32(p + 20);
	result.resolution = le32(p + 24);
	if (result.minimum > result.maximum)
		return EINVAL;

	*info = result;
	return 0;
}

int
virtio_input_axis_project(const struct virtio_input_axis *axis,
    int32_t value, uint32_t extent, uint32_t *position)
{
	uint64_t span, offset;

	if (axis == NULL || position == NULL || extent == 0 ||
	    axis->minimum >= axis->maximum ||
	    value < axis->minimum || value > axis->maximum)
		return EINVAL;

	/* The subtraction is performed at 64 bits before computing
	 * the ratio. Both factors in the product fit in uint32_t.
	 */
	span = (uint64_t)((int64_t)axis->maximum - axis->minimum);
	offset = (uint64_t)((int64_t)value - axis->minimum);
	*position = (uint32_t)(offset * (extent - 1U) / span);
	return 0;
}

static uint64_t
ceil_ratio(uint64_t numerator, uint32_t denominator)
{
	return numerator / denominator + (numerator % denominator != 0);
}

int
virtio_input_axis_bucket(const struct virtio_input_axis *axis,
    uint32_t extent, uint32_t position, struct virtio_input_axis_bucket *out)
{
	struct virtio_input_axis_bucket result;
	uint64_t span, low, high;
	uint32_t scale;

	if (axis == NULL || out == NULL || extent == 0 ||
	    position >= extent || axis->minimum >= axis->maximum)
		return EINVAL;
	span = (uint64_t)((int64_t)axis->maximum - axis->minimum);
	scale = extent - 1U;
	if (scale == 0) {
		low = 0;
		high = span;
	} else {
		low = ceil_ratio((uint64_t)position * span, scale);
		high = position == scale ? span :
		    ceil_ratio((uint64_t)(position + 1U) * span, scale) - 1;
	}
	if (low > high)
		return ENOENT;
	result.minimum = (int32_t)((int64_t)axis->minimum + (int64_t)low);
	result.maximum = (int32_t)((int64_t)axis->minimum + (int64_t)high);
	*out = result;
	return 0;
}
