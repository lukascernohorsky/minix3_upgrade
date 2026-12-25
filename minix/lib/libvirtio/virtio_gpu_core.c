/* CPU-only VirtIO GPU display metadata helpers. MINIX BSD license. */
#include <errno.h>
#include <string.h>

#include "virtio_gpu_core.h"

#define GPU_RESP_OK_DISPLAY_INFO UINT32_C(0x1101)
#define GPU_RESPONSE_HEADER_BYTES 24U
#define GPU_SCANOUT_BYTES 24U

static uint32_t
le32(const uint8_t *p)
{
	return (uint32_t)p[0] | (uint32_t)p[1] << 8 |
	    (uint32_t)p[2] << 16 | (uint32_t)p[3] << 24;
}

int
virtio_gpu_config_decode(const uint8_t *p, size_t len,
    struct virtio_gpu_config_metadata *config)
{
	struct virtio_gpu_config_metadata result;

	if (p == NULL || config == NULL || len != VIRTIO_GPU_CONFIG_BYTES)
		return EINVAL;

	result.events_pending = le32(p);
	/* p+4 is events_clear, deliberately not interpreted. */
	result.num_scanouts = le32(p + 8);
	result.num_capsets = le32(p + 12);
	if (result.num_scanouts > VIRTIO_GPU_MAX_SCANOUTS)
		return EINVAL;

	*config = result;
	return 0;
}

int
virtio_gpu_display_decode(const uint8_t *p, size_t len, uint32_t count,
    struct virtio_gpu_display_metadata *display)
{
	struct virtio_gpu_display_metadata result;

	if (p == NULL || display == NULL || len != VIRTIO_GPU_DISPLAY_REPLY_BYTES ||
	    count > VIRTIO_GPU_MAX_SCANOUTS)
		return EINVAL;
	/* Only the metadata-only, unfenced control response with context
	 * zero is in scope. Fenced or per-ring context response handling
	 * belongs to the future transport.
	 */
	if (le32(p) != GPU_RESP_OK_DISPLAY_INFO)
		return EPROTO;
	if (le32(p + 4) != 0 || le32(p + 16) != 0)
		return ENOTSUP;

	memset(&result, 0, sizeof(result));
	result.count = count;
	for (uint32_t i = 0; i < count; i++) {
		const uint8_t *entry = p + GPU_RESPONSE_HEADER_BYTES +
		    i * GPU_SCANOUT_BYTES;
		struct virtio_gpu_scanout_metadata *mode = &result.scanout[i];
		uint32_t enabled = le32(entry + 16);

		if (enabled == 0)
			continue;
		if (enabled != 1)
			return EINVAL;
		mode->x = le32(entry);
		mode->y = le32(entry + 4);
		mode->width = le32(entry + 8);
		mode->height = le32(entry + 12);
		mode->flags = le32(entry + 20);
		if (mode->width == 0 || mode->height == 0 ||
		    mode->width > UINT32_MAX - mode->x ||
		    mode->height > UINT32_MAX - mode->y)
			return EINVAL;

		mode->enabled = 1;
		result.enabled_count++;
	}

	*display = result;
	return 0;
}

int
virtio_gpu_display_bounds(const struct virtio_gpu_display_metadata *display,
    struct virtio_gpu_display_bounds *bounds)
{
	struct virtio_gpu_display_bounds result;
	uint32_t right = 0, bottom = 0;

	if (display == NULL || bounds == NULL ||
	    display->count > VIRTIO_GPU_MAX_SCANOUTS)
		return EINVAL;

	memset(&result, 0, sizeof(result));
	for (uint32_t i = 0; i < display->count; i++) {
		const struct virtio_gpu_scanout_metadata *mode =
		    &display->scanout[i];

		if (!mode->enabled)
			continue;
		if (mode->enabled != 1 || mode->width == 0 ||
		    mode->height == 0 || mode->width > UINT32_MAX - mode->x ||
		    mode->height > UINT32_MAX - mode->y)
			return EINVAL;

		if (result.count == 0 || mode->x < result.x)
			result.x = mode->x;
		if (result.count == 0 || mode->y < result.y)
			result.y = mode->y;
		if (mode->x + mode->width > right)
			right = mode->x + mode->width;
		if (mode->y + mode->height > bottom)
			bottom = mode->y + mode->height;
		result.count++;
	}
	if (result.count != display->enabled_count)
		return EINVAL;
	if (result.count) {
		result.width = right - result.x;
		result.height = bottom - result.y;
	}
	*bounds = result;
	return 0;
}

int
virtio_gpu_display_pair_inventory(const struct virtio_gpu_display_metadata *display,
    struct virtio_gpu_display_pair_inventory *inventory)
{
	struct virtio_gpu_display_pair_inventory result = {
	    .coincident = 0, .overlapping = 0, .disjoint = 0
	};
	struct virtio_gpu_display_bounds bounds;
	int r;

	if (inventory == NULL)
		return EINVAL;
	r = virtio_gpu_display_bounds(display, &bounds);
	if (r != 0)
		return r;

	for (uint32_t i = 0; i < display->count; i++) {
		const struct virtio_gpu_scanout_metadata *a = &display->scanout[i];

		if (!a->enabled)
			continue;
		for (uint32_t j = i + 1; j < display->count; j++) {
			const struct virtio_gpu_scanout_metadata *b = &display->scanout[j];

			if (!b->enabled)
				continue;
			if (a->x == b->x && a->y == b->y &&
			    a->width == b->width && a->height == b->height)
				result.coincident++;
			else if (a->x < b->x + b->width && b->x < a->x + a->width &&
			    a->y < b->y + b->height && b->y < a->y + a->height)
				result.overlapping++;
			else
				result.disjoint++;
		}
	}
	*inventory = result;
	return 0;
}

int
virtio_gpu_display_locate(const struct virtio_gpu_display_metadata *display,
    uint32_t x, uint32_t y, struct virtio_gpu_display_location *location)
{
	struct virtio_gpu_display_bounds bounds;
	struct virtio_gpu_display_location result;
	int r;

	if (location == NULL)
		return EINVAL;
	r = virtio_gpu_display_bounds(display, &bounds);
	if (r != 0)
		return r;

	if (bounds.count == 0 || x < bounds.x || y < bounds.y ||
	    x - bounds.x >= bounds.width || y - bounds.y >= bounds.height)
		return ENOENT;

	for (uint32_t i = 0; i < display->count; i++) {
		const struct virtio_gpu_scanout_metadata *mode =
		    &display->scanout[i];

		if (!mode->enabled || x < mode->x || y < mode->y ||
		    x - mode->x >= mode->width || y - mode->y >= mode->height)
			continue;

		result.scanout = i;
		result.x = x - mode->x;
		result.y = y - mode->y;
		*location = result;
		return 0;
	}
	return ENOENT;
}

int
virtio_gpu_scanout_aspect(const struct virtio_gpu_scanout_metadata *mode,
    struct virtio_gpu_scanout_aspect *aspect)
{
	struct virtio_gpu_scanout_aspect result;
	uint32_t a, b;

	if (mode == NULL || aspect == NULL)
		return EINVAL;
	if (!mode->enabled)
		return ENOENT;
	if (mode->enabled != 1 || mode->width == 0 || mode->height == 0)
		return EINVAL;

	a = mode->width;
	b = mode->height;
	while (b != 0) {
		uint32_t remainder = a % b;
		a = b;
		b = remainder;
	}
	result.width = mode->width / a;
	result.height = mode->height / a;
	*aspect = result;
	return 0;
}
