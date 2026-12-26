#!/bin/sh
# CPU-only VirtIO input capability fixtures; no event or device access.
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
#include "virtio_input_core.h"

static void config(uint8_t *p, uint8_t select, uint8_t subselect,
    uint8_t size)
{
	memset(p, 0, VIRTIO_INPUT_CONFIG_BYTES);
	p[0] = select;
	p[1] = subselect;
	p[2] = size;
}

static void check_buckets(const struct virtio_input_axis *axis, uint32_t extent)
{
	struct virtio_input_axis_bucket bucket;
	uint32_t value;
	int64_t next = axis->minimum;
	for (uint32_t i = 0; i < extent; i++) {
		assert(virtio_input_axis_bucket(axis, extent, i, &bucket) == 0);
		assert(bucket.minimum == next && bucket.minimum <= bucket.maximum);
		assert(virtio_input_axis_project(axis, bucket.minimum, extent, &value) == 0 && value == i);
		assert(virtio_input_axis_project(axis, bucket.maximum, extent, &value) == 0 && value == i);
		next = (int64_t)bucket.maximum + 1;
	}
	assert(next == (int64_t)axis->maximum + 1);
}

int main(void)
{
	uint8_t frame[VIRTIO_INPUT_CONFIG_BYTES];
	struct virtio_input_name name;
	struct virtio_input_ids ids;
	struct virtio_input_bitmap bitmap;
	struct virtio_input_axis axis;
    struct virtio_input_axis_bucket bucket;
	uint32_t position;
	static const uint8_t identifiers[] = {6,0,0xf4,0x1a,0x52,0x10,1,0};
	static const uint8_t tablet[] = {
		0,0,0,0, 0xff,0x7f,0,0, 0,0,0,0, 0,0,0,0, 10,0,0,0
	};
	static const uint8_t joystick[] = {
		0,0x80,0xff,0xff, 0xff,0x7f,0,0, 5,0,0,0, 16,0,0,0, 1,0,0,0
	};

	config(frame, VIRTIO_INPUT_NAME_SELECT, 0, 20);
	memcpy(frame + 8, "QEMU Virtio Keyboard", 20);
	assert(virtio_input_name_decode(frame, sizeof(frame), &name) == 0 &&
	    name.length == 20 && !memcmp(name.bytes, "QEMU Virtio Keyboard", 20) &&
	    name.bytes[20] == 0);
	config(frame, VIRTIO_INPUT_ID_SELECT, 0, sizeof(identifiers));
	memcpy(frame + 8, identifiers, sizeof(identifiers));
	assert(virtio_input_ids_decode(frame, sizeof(frame), &ids) == 0 &&
	    ids.bus == 6 && ids.vendor == 0x1af4 &&
	    ids.product == 0x1052 && ids.version == 1);

	/* Key and relative-motion capabilities: only bit metadata,
	 * no event records or publication to any input subsystem. */
	config(frame, VIRTIO_INPUT_BITS_SELECT, 1, 4);
	frame[8 + 3] = 0x50;
	assert(virtio_input_bitmap_decode(frame, sizeof(frame),
	    VIRTIO_INPUT_BITS_SELECT, 1, &bitmap) == 0 &&
	    bitmap.length == 4 && bitmap.subselect == 1 &&
	    virtio_input_bitmap_has(&bitmap, 28) &&
	    virtio_input_bitmap_has(&bitmap, 30) &&
	    !virtio_input_bitmap_has(&bitmap, 31) &&
	    !virtio_input_bitmap_has(&bitmap, 32));
	config(frame, VIRTIO_INPUT_BITS_SELECT, 2, 1);
	frame[8] = 0x03;
	assert(virtio_input_bitmap_decode(frame, sizeof(frame),
	    VIRTIO_INPUT_BITS_SELECT, 2, &bitmap) == 0 &&
	    virtio_input_bitmap_has(&bitmap, 0) &&
	    virtio_input_bitmap_has(&bitmap, 1) &&
	    !virtio_input_bitmap_has(&bitmap, 2));
	/* Empty response represents an unsupported capability group. */
	config(frame, VIRTIO_INPUT_PROP_SELECT, 0, 0);
	assert(virtio_input_bitmap_decode(frame, sizeof(frame),
	    VIRTIO_INPUT_PROP_SELECT, 0, &bitmap) == 0 &&
	    bitmap.length == 0 && !virtio_input_bitmap_has(&bitmap, 0));

	config(frame, VIRTIO_INPUT_ABS_SELECT, 0, sizeof(tablet));
	memcpy(frame + 8, tablet, sizeof(tablet));
	assert(virtio_input_axis_decode(frame, sizeof(frame), 0, &axis) == 0 &&
	    axis.minimum == 0 && axis.maximum == 32767 &&
	    axis.resolution == 10);
	/* Numerical examples only: a 1920-wide logical coordinate
	 * interval, without input delivery or association with a display. */
	assert(virtio_input_axis_project(&axis, 0, 1920, &position) == 0 &&
	    position == 0);
	assert(virtio_input_axis_project(&axis, 32767, 1920, &position) == 0 &&
	    position == 1919);
	assert(virtio_input_axis_project(&axis, 16384, 1920, &position) == 0 &&
	    position == 959);
	assert(virtio_input_axis_project(&axis, 16384, 1, &position) == 0 &&
	    position == 0);
    check_buckets(&axis, 1920);
    check_buckets(&axis, 1);
	config(frame, VIRTIO_INPUT_ABS_SELECT, 1, sizeof(joystick));
	memcpy(frame + 8, joystick, sizeof(joystick));
	assert(virtio_input_axis_decode(frame, sizeof(frame), 1, &axis) == 0 &&
	    axis.minimum == -32768 && axis.maximum == 32767 &&
	    axis.fuzz == 5 && axis.flat == 16 && axis.resolution == 1);
	/* Signed axis metadata can use the same arithmetic for hypothetical
	 * positions in a logical interval of 256 indices. */
	assert(virtio_input_axis_project(&axis, -32768, 256, &position) == 0 &&
	    position == 0);
	assert(virtio_input_axis_project(&axis, 0, 256, &position) == 0 &&
	    position == 127);
	assert(virtio_input_axis_project(&axis, 32767, 256, &position) == 0 &&
	    position == 255);
    check_buckets(&axis, 256);
    axis.minimum = 0; axis.maximum = 3;
    for (uint32_t i = 0; i < 7; i++) {
        bucket.minimum = -99; bucket.maximum = -98;
        int rc = virtio_input_axis_bucket(&axis, 7, i, &bucket);
        if (i % 2 == 0) {
            assert(rc == 0 && bucket.minimum == (int32_t)(i/2) && bucket.maximum == bucket.minimum);
        } else {
            assert(rc == ENOENT && bucket.minimum == -99 && bucket.maximum == -98);
        }
    }
    assert(virtio_input_axis_bucket(&axis, 0, 0, &bucket) == EINVAL);
    assert(virtio_input_axis_bucket(&axis, 7, 7, &bucket) == EINVAL);
    assert(virtio_input_axis_bucket(NULL, 7, 0, &bucket) == EINVAL);
    assert(virtio_input_axis_bucket(&axis, 7, 0, NULL) == EINVAL);
	puts("VirtIO input CPU-only names, IDs, bitmap and absolute axis fixtures passed");
	return 0;
}
C
"${CC:-cc}" -std=c99 -Wall -Wextra -Werror -pedantic -fsanitize=undefined \
    -fno-sanitize-recover=all -I"$lib" "$tmp/test.c" \
    "$lib/virtio_input_core.c" -o "$tmp/test"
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
    -c "$lib/virtio_input_core.c" -o "$tmp/input32.o"
LC_ALL=C "${READELF:-readelf}" -h "$tmp/input32.o" | grep -Eq 'Class:[[:space:]]+ELF32'
echo 'VirtIO input production core ELF32 compile passed'
