#!/bin/sh
# CPU-only VirtIO GPU display metadata fixture; no command or device access.
set -eu
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
trap 'exit 1' HUP INT TERM
lib=minix/lib/libvirtio
cat > "$tmp/test.c" <<'C'
#include <assert.h>
#include <errno.h>
#include <stdio.h>
#include <string.h>
#include "virtio_gpu_core.h"

static void wire32(uint8_t *p, uint32_t value)
{
	for (size_t i = 0; i < 4; i++) {
		p[i] = (uint8_t)value;
		value >>= 8;
	}
}

static void mode(uint8_t *p, uint32_t x, uint32_t y, uint32_t width,
    uint32_t height)
{
	wire32(p, x);
	wire32(p + 4, y);
	wire32(p + 8, width);
	wire32(p + 12, height);
	wire32(p + 16, 1);
}

int main(void)
{
	struct virtio_gpu_config_metadata cfg;
	struct virtio_gpu_display_metadata display;
	struct virtio_gpu_display_bounds bounds;
	struct virtio_gpu_display_pair_inventory pairs;
	struct virtio_gpu_display_location location;
	struct virtio_gpu_scanout_aspect aspect;
	uint8_t frame[VIRTIO_GPU_DISPLAY_REPLY_BYTES] = {0};
	uint8_t config[VIRTIO_GPU_CONFIG_BYTES] = {
		1,0,0,0, 0,0,0,0, 3,0,0,0, 0,0,0,0
	};

	assert(virtio_gpu_config_decode(config, sizeof(config), &cfg) == 0 &&
	    cfg.events_pending == VIRTIO_GPU_DISPLAY_EVENT &&
	    cfg.num_scanouts == 3 && cfg.num_capsets == 0);
	wire32(frame, 0x1101);
	mode(frame + 24, 0, 0, 1280, 800);
	mode(frame + 48, 1280, 0, 1920, 1080);
	/* Third scanout is disabled. Outside the configured count is not
	 * part of the display topology.
	 */
	assert(virtio_gpu_display_decode(frame, sizeof(frame), cfg.num_scanouts,
	    &display) == 0 && display.count == 3 && display.enabled_count == 2);
	assert(display.scanout[0].enabled && display.scanout[0].x == 0 &&
	    display.scanout[0].width == 1280 && display.scanout[0].height == 800);
	assert(display.scanout[1].enabled && display.scanout[1].x == 1280 &&
	    display.scanout[1].width == 1920 && display.scanout[1].height == 1080);
	assert(!display.scanout[2].enabled && display.scanout[2].width == 0 &&
	    display.scanout[2].height == 0 && !display.scanout[3].enabled);
	assert(virtio_gpu_scanout_aspect(&display.scanout[0], &aspect) == 0 &&
	    aspect.width == 8 && aspect.height == 5);
	assert(virtio_gpu_scanout_aspect(&display.scanout[1], &aspect) == 0 &&
	    aspect.width == 16 && aspect.height == 9);
	assert(virtio_gpu_scanout_aspect(&display.scanout[2], &aspect) == ENOENT &&
	    aspect.width == 16 && aspect.height == 9);


	assert(virtio_gpu_display_bounds(&display, &bounds) == 0 &&
	    bounds.count == 2 && bounds.x == 0 && bounds.y == 0 &&
	    bounds.width == 3200 && bounds.height == 1080);
	assert(virtio_gpu_display_pair_inventory(&display, &pairs) == 0 &&
	    pairs.coincident == 0 && pairs.overlapping == 0 && pairs.disjoint == 1);
	assert(virtio_gpu_display_locate(&display, 0, 0, &location) == 0 &&
	    location.scanout == 0 && location.x == 0 && location.y == 0);
	assert(virtio_gpu_display_locate(&display, 1280, 799, &location) == 0 &&
	    location.scanout == 1 && location.x == 0 && location.y == 799);
	/* Empty desktop space beneath the shorter left screen. */
	assert(virtio_gpu_display_locate(&display, 500, 900, &location) ==
	    ENOENT && location.scanout == 1 && location.y == 799);
	/* Reported display rectangles can overlap and have a nonzero
	 * origin; this is a topology bounding box, not summed pixel area. */
	mode(frame + 24, 100, 200, 1280, 800);
	mode(frame + 48, 1000, 300, 1920, 1080);
	assert(virtio_gpu_display_decode(frame, sizeof(frame), 3, &display) == 0);
	assert(virtio_gpu_display_bounds(&display, &bounds) == 0 &&
	    bounds.count == 2 && bounds.x == 100 && bounds.y == 200 &&
	    bounds.width == 2820 && bounds.height == 1180);
	assert(virtio_gpu_display_locate(&display, 1100, 400, &location) == 0 &&
	    location.scanout == 0 && location.x == 1000 && location.y == 200);
	assert(virtio_gpu_display_locate(&display, 1500, 400, &location) == 0 &&
	    location.scanout == 1 && location.x == 500 && location.y == 100);
	assert(virtio_gpu_display_pair_inventory(&display, &pairs) == 0 &&
	    pairs.coincident == 0 && pairs.overlapping == 1 && pairs.disjoint == 0);
	mode(frame + 72, 100, 200, 1280, 800);
	assert(virtio_gpu_display_decode(frame, sizeof(frame), 3, &display) == 0);
	assert(virtio_gpu_display_pair_inventory(&display, &pairs) == 0 &&
	    pairs.coincident == 1 && pairs.overlapping == 2 && pairs.disjoint == 0);
	assert(virtio_gpu_display_pair_inventory(NULL, &pairs) == EINVAL &&
	    pairs.coincident == 1 && pairs.overlapping == 2);

	/* Normal headless configuration, and a single reconfigured
	 * display snapshot: earlier metadata is not retained. */
	memset(config, 0, sizeof(config));
	assert(virtio_gpu_config_decode(config, sizeof(config), &cfg) == 0 &&
	    cfg.num_scanouts == 0 && cfg.events_pending == 0);
	memset(frame, 0, sizeof(frame));
	wire32(frame, 0x1101);
	assert(virtio_gpu_display_decode(frame, sizeof(frame), cfg.num_scanouts,
	    &display) == 0 && display.count == 0 && display.enabled_count == 0);
	assert(virtio_gpu_display_bounds(&display, &bounds) == 0 &&
	    bounds.count == 0 && bounds.x == 0 && bounds.y == 0 &&
	    bounds.width == 0 && bounds.height == 0);
	assert(virtio_gpu_display_pair_inventory(&display, &pairs) == 0 &&
	    pairs.coincident == 0 && pairs.overlapping == 0 && pairs.disjoint == 0);
	assert(virtio_gpu_display_locate(&display, 0, 0, &location) ==
	    ENOENT && location.scanout == 1 && location.x == 500);
	wire32(config + 8, 1);
	assert(virtio_gpu_config_decode(config, sizeof(config), &cfg) == 0);
	mode(frame + 24, 0, 0, 1024, 768);
	assert(virtio_gpu_display_decode(frame, sizeof(frame), cfg.num_scanouts,
	    &display) == 0 && display.count == 1 && display.enabled_count == 1 &&
	    display.scanout[0].width == 1024 && display.scanout[0].height == 768 &&
	    !display.scanout[1].enabled);
	assert(virtio_gpu_display_bounds(&display, &bounds) == 0 &&
	    bounds.count == 1 && bounds.x == 0 && bounds.y == 0 &&
	    bounds.width == 1024 && bounds.height == 768);
	assert(virtio_gpu_display_pair_inventory(&display, &pairs) == 0 &&
	    pairs.coincident == 0 && pairs.overlapping == 0 && pairs.disjoint == 0);
	assert(virtio_gpu_display_locate(&display, 1023, 767, &location) == 0 &&
	    location.scanout == 0 && location.x == 1023 && location.y == 767);
	assert(virtio_gpu_display_locate(&display, 1024, 767, &location) ==
	    ENOENT && location.x == 1023);
	assert(virtio_gpu_scanout_aspect(&display.scanout[0], &aspect) == 0 &&
	    aspect.width == 4 && aspect.height == 3);

	/* Portrait, square and low-resolution desktop observations. */
	mode(frame + 24, 0, 0, 1080, 1920);
	assert(virtio_gpu_display_decode(frame, sizeof(frame), 1, &display) == 0);
	assert(virtio_gpu_scanout_aspect(&display.scanout[0], &aspect) == 0 &&
	    aspect.width == 9 && aspect.height == 16);
	mode(frame + 24, 0, 0, 800, 800);
	assert(virtio_gpu_display_decode(frame, sizeof(frame), 1, &display) == 0);
	assert(virtio_gpu_scanout_aspect(&display.scanout[0], &aspect) == 0 &&
	    aspect.width == 1 && aspect.height == 1);
	mode(frame + 24, 2, 4, 1024, 600);
	assert(virtio_gpu_display_decode(frame, sizeof(frame), 1, &display) == 0);
	assert(virtio_gpu_scanout_aspect(&display.scanout[0], &aspect) == 0 &&
	    aspect.width == 128 && aspect.height == 75);
	assert(virtio_gpu_scanout_aspect(NULL, &aspect) == EINVAL &&
	    aspect.width == 128 && aspect.height == 75);

	puts("VirtIO GPU CPU-only config and display metadata fixtures passed");
	return 0;
}
C
"${CC:-cc}" -std=c99 -Wall -Wextra -Werror -pedantic -fsanitize=undefined \
    -fno-sanitize-recover=all -I"$lib" "$tmp/test.c" \
    "$lib/virtio_gpu_core.c" -o "$tmp/test"
"$tmp/test"
mkdir "$tmp/machine"
for dir in sys/arch/i386/include minix/include/arch/i386/include; do
    for header in "$PWD/$dir/"*; do
        ln -sf "$header" "$tmp/machine/${header##*/}"
    done
done
ln -s "$PWD/sys/arch/i386/include" "$tmp/i386"
ln -s "$PWD/sys/arch/x86/include" "$tmp/x86"
ln -s "$PWD/sys/sys/stdint.h" "$tmp/stdint.h"
"${CC:-cc}" -m32 -std=gnu99 -ffreestanding -fno-builtin \
    -D__minix -D__NetBSD__ -D_MINIX -D_MINIX_SYSTEM=1 \
    -I"$tmp" -Iminix/include -Iinclude -Isys -I"$lib" \
    -Wall -Wextra -Wstrict-prototypes -Wmissing-prototypes -Wshadow -Werror \
    -c "$lib/virtio_gpu_core.c" -o "$tmp/gpu32.o"
LC_ALL=C "${READELF:-readelf}" -h "$tmp/gpu32.o" | grep -Eq 'Class:[[:space:]]+ELF32'
echo 'VirtIO GPU production core ELF32 compile passed'
