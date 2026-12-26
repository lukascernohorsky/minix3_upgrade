/*
 * CPU-only modern VirtIO GPU display configuration metadata.
 * MINIX BSD license. No rendering, command construction or device actions.
 */
#ifndef MINIX_LIBVIRTIO_GPU_CORE_H
#define MINIX_LIBVIRTIO_GPU_CORE_H

#include <stddef.h>
#include <stdint.h>

#define VIRTIO_GPU_CONFIG_BYTES 16U
#define VIRTIO_GPU_MAX_SCANOUTS 16U
#define VIRTIO_GPU_DISPLAY_REPLY_BYTES 408U
#define VIRTIO_GPU_DISPLAY_EVENT UINT32_C(1)

struct virtio_gpu_config_metadata {
	uint32_t events_pending;
	uint32_t num_scanouts, num_capsets;
};

struct virtio_gpu_scanout_metadata {
	uint32_t x, y, width, height, flags;
	int enabled;
};

struct virtio_gpu_display_metadata {
	uint32_t count, enabled_count;
	struct virtio_gpu_scanout_metadata scanout[VIRTIO_GPU_MAX_SCANOUTS];
};

/*
 * Bounding rectangle of enabled scanouts in reported coordinate space.
 * A headless display has no rectangle (count and dimensions are zero).
 * This is display topology metadata, not a framebuffer or resource size.
 */
struct virtio_gpu_display_bounds {
	uint32_t x, y, width, height, count;
};

int virtio_gpu_display_bounds(const struct virtio_gpu_display_metadata *,
    struct virtio_gpu_display_bounds *);

/* Unordered enabled rectangle pairs; edge-touch is disjoint.
 * Coincident geometry is not proof of hardware mirroring.
 * Output is unmodified on failure; caller objects must not overlap. */
struct virtio_gpu_display_pair_inventory {
	uint32_t coincident, overlapping, disjoint;
};
int virtio_gpu_display_pair_inventory(const struct virtio_gpu_display_metadata *,
    struct virtio_gpu_display_pair_inventory *);

/*
 * Find an enabled scanout covering a reported desktop point. Overlapping
 * outputs use the lowest scanout index; gaps and headless return ENOENT.
 * Coordinates are local to the selected rectangle, not input events.
 * Does not select a hardware output, render, or publish any event.
 * Output is unmodified on failure; caller objects must not overlap.
 */
struct virtio_gpu_display_location {
	uint32_t scanout, x, y;
};

int virtio_gpu_display_locate(const struct virtio_gpu_display_metadata *,
    uint32_t, uint32_t, struct virtio_gpu_display_location *);

/*
 * Reduced ratio of the dimensions of an already decoded enabled scanout.
 * This is logical display shape, not physical pixel aspect or resource size.
 * A disabled output returns ENOENT; unavailable arguments return EINVAL.
 * Output is unmodified on failure; caller objects must not overlap.
 */
struct virtio_gpu_scanout_aspect {
	uint32_t width, height;
};

int virtio_gpu_scanout_aspect(const struct virtio_gpu_scanout_metadata *,
    struct virtio_gpu_scanout_aspect *);

/*
 * Decode an independently obtained coherent modern little-endian config
 * snapshot or a completed unfenced context-zero DISPLAY_INFO response.
 * Do not interpret events_clear or acknowledge events; disabled scanouts
 * are not display modes. These helpers do not allocate resources,
 * qualify framebuffer dimensions/format or construct GPU commands.
 * The caller owns transport identity, coherency and completion checks.
 * Publish output only on success. Input and output must not overlap.
 */
int virtio_gpu_config_decode(const uint8_t *, size_t,
    struct virtio_gpu_config_metadata *);
int virtio_gpu_display_decode(const uint8_t *, size_t, uint32_t,
    struct virtio_gpu_display_metadata *);

#endif
