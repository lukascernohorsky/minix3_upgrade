#!/bin/sh
# CPU-only VirtIO-SCSI metadata fixture; no command or device access.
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
#include "virtio_scsi_core.h"

int main(void)
{
	struct virtio_scsi_config_metadata config;
	struct virtio_scsi_disk_identity identity;
	struct virtio_scsi_disk_labels labels;
	struct virtio_scsi_disk_capacity capacity, other;
	struct virtio_scsi_capacity_comparison comparison;
	struct virtio_scsi_reported_geometry geometry;
	static const uint8_t cfg[VIRTIO_SCSI_CONFIG_BYTES] = {
		1,0,0,0, 128,0,0,0, 255,255,0,0, 128,0,0,0,
		16,0,0,0, 96,0,0,0, 32,0,0,0,
		0,0, 255,0, 255,63,0,0
	};
	uint8_t inquiry[VIRTIO_SCSI_INQUIRY_BYTES] = {0};
	/* Standard big-endian capacity metadata, including a medium
	 * larger than 4 GiB and a last LBA beyond 32 bits.
	 */
	static const uint8_t cap10[VIRTIO_SCSI_CAPACITY10_BYTES] = {
		0,0x9f,0xff,0xff, 0,0,2,0
	};
	static const uint8_t cap10_large[VIRTIO_SCSI_CAPACITY10_BYTES] = {
		0xff,0xff,0xff,0xff, 0,0,2,0
	};
	static const uint8_t cap16[VIRTIO_SCSI_CAPACITY16_BYTES] = {
		0,0,0,1,0,0,0,15, 0,0,0x10,0
	};
	/* Ordinary 512-byte logical / 4096-byte reported physical
	 * geometry; no actual device, read, write or alignment operation. */
	uint8_t cap16_512e[VIRTIO_SCSI_CAPACITY16_BYTES] = {
		0,0,0,0,0,0x9f,0xff,0xff, 0,0,2,0, 0,3,0,0
	};
	static const uint8_t cap16_same_bytes[VIRTIO_SCSI_CAPACITY16_BYTES] = {
		0,0,0,0,0,0x13,0xff,0xff, 0,0,0x10,0
	};
	static const uint8_t cap10_single[VIRTIO_SCSI_CAPACITY10_BYTES] = {
		0,0,0,0, 0,0,2,0
	};

	assert(virtio_scsi_config_decode(cfg, sizeof(cfg), &config) == 0 &&
	    config.num_queues == 1 && config.seg_max == 128 &&
	    config.max_sectors == 65535 && config.cmd_per_lun == 128 &&
	    config.event_info_size == 16 && config.sense_size == 96 &&
	    config.cdb_size == 32 && config.max_channel == 0 &&
	    config.max_target == 255 && config.max_lun == 16383);

	inquiry[1] = 0x80;
	inquiry[2] = 6;
	inquiry[4] = sizeof(inquiry) - 5;
	memcpy(inquiry + 8, "QEMU    ", 8);
	memcpy(inquiry + 16, "VIRTUAL DISK    ", 16);
	memcpy(inquiry + 32, "1.0 ", 4);
	assert(virtio_scsi_inquiry_decode(inquiry, sizeof(inquiry), &identity) == 0 &&
	    identity.version == 6 && identity.removable &&
	    !memcmp(identity.vendor, "QEMU    ", 8) &&
	    !memcmp(identity.product, "VIRTUAL DISK    ", 16) &&
	    !memcmp(identity.revision, "1.0 ", 4));
	/* Separate display labels retain internal spaces and omit padding;
	 * the original wire metadata remains unchanged. */
	assert(virtio_scsi_identity_labels(&identity, &labels) == 0 &&
	    !strcmp(labels.vendor, "QEMU") &&
	    !strcmp(labels.product, "VIRTUAL DISK") &&
	    !strcmp(labels.revision, "1.0") &&
	    !memcmp(identity.vendor, "QEMU    ", 8));
	/* Unpadded fields use their full width and an unspecified revision
	 * becomes an empty label rather than a guessed identity. */
	memcpy(inquiry + 8, "VENDOR01", 8);
	memcpy(inquiry + 16, "VIRTUAL DISK 001", 16);
	memset(inquiry + 32, ' ', 4);
	assert(virtio_scsi_inquiry_decode(inquiry, sizeof(inquiry), &identity) == 0);
	assert(virtio_scsi_identity_labels(&identity, &labels) == 0 &&
	    !strcmp(labels.vendor, "VENDOR01") &&
	    !strcmp(labels.product, "VIRTUAL DISK 001") &&
	    !strcmp(labels.revision, ""));

	assert(virtio_scsi_capacity10_decode(cap10, sizeof(cap10), &capacity) == 0 &&
	    capacity.logical_block_size == 512 &&
	    capacity.last_lba == UINT64_C(0x9fffff) &&
	    capacity.block_count == UINT64_C(0xa00000) &&
	    capacity.bytes == UINT64_C(0x140000000));
	assert(virtio_scsi_capacity10_decode(cap10_single, sizeof(cap10_single),
	    &capacity) == 0 && capacity.block_count == 1 &&
	    capacity.bytes == 512);
	/* A large medium's normal capacity10 sentinel is not a capacity. */
	assert(virtio_scsi_capacity10_decode(cap10_large, sizeof(cap10_large),
	    &capacity) == EOVERFLOW && capacity.bytes == 512);
	assert(virtio_scsi_capacity16_decode(cap16, sizeof(cap16), &capacity) == 0 &&
	    capacity.logical_block_size == 4096 &&
	    capacity.last_lba == UINT64_C(0x10000000f) &&
	    capacity.block_count == UINT64_C(0x100000010) &&
	    capacity.bytes == UINT64_C(0x100000010000));
	assert(virtio_scsi_capacity16_geometry_decode(cap16, sizeof(cap16),
	    &geometry) == 0 && geometry.logical_blocks_per_physical == 1 &&
	    geometry.physical_block_bytes == 4096 &&
	    geometry.lowest_aligned_lba == 0 &&
	    geometry.lowest_aligned_byte == 0);
	assert(virtio_scsi_capacity16_geometry_decode(cap16_512e,
	    sizeof(cap16_512e), &geometry) == 0 &&
	    geometry.logical_blocks_per_physical == 8 &&
	    geometry.physical_block_bytes == 4096 &&
	    geometry.lowest_aligned_lba == 0 &&
	    geometry.lowest_aligned_byte == 0);
	/* A reported nonzero lowest aligned logical block is kept as
	 * numeric metadata independently of the size and other flags. */
	cap16_512e[15] = 1;
	assert(virtio_scsi_capacity16_geometry_decode(cap16_512e,
	    sizeof(cap16_512e), &geometry) == 0 &&
	    geometry.logical_blocks_per_physical == 8 &&
	    geometry.physical_block_bytes == 4096 &&
	    geometry.lowest_aligned_lba == 1 &&
	    geometry.lowest_aligned_byte == 512);
	/* Two ordinary descriptions have the same 5 GiB capacity but
	 * different logical block sizes and counts. No relationship
	 * between the actual devices is assumed. */
	assert(virtio_scsi_capacity10_decode(cap10, sizeof(cap10), &capacity)
	    == 0);
	assert(virtio_scsi_capacity16_decode(cap16_same_bytes,
	    sizeof(cap16_same_bytes), &other) == 0);
	assert(virtio_scsi_capacity_compare(&capacity, &other, &comparison)
	    == 0 && comparison.byte_order == 0 &&
	    comparison.distance_bytes == 0 && !comparison.equal_block_count &&
	    !comparison.equal_logical_block_size);
	assert(virtio_scsi_capacity_compare(&capacity, &capacity, &comparison)
	    == 0 && comparison.byte_order == 0 &&
	    comparison.distance_bytes == 0 && comparison.equal_block_count &&
	    comparison.equal_logical_block_size);
	assert(virtio_scsi_capacity16_decode(cap16, sizeof(cap16), &other) == 0);
	assert(virtio_scsi_capacity_compare(&capacity, &other, &comparison)
	    == 0 && comparison.byte_order == -1 &&
	    comparison.distance_bytes == other.bytes - capacity.bytes &&
	    !comparison.equal_logical_block_size);
	assert(virtio_scsi_capacity_compare(&other, &capacity, &comparison)
	    == 0 && comparison.byte_order == 1 &&
	    comparison.distance_bytes == other.bytes - capacity.bytes);
	puts("VirtIO-SCSI CPU-only config, inquiry and capacity fixtures passed");
	return 0;
}
C
"${CC:-cc}" -std=c99 -Wall -Wextra -Werror -pedantic -fsanitize=undefined \
    -fno-sanitize-recover=all -I"$lib" "$tmp/test.c" \
    "$lib/virtio_scsi_core.c" -o "$tmp/test"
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
    -c "$lib/virtio_scsi_core.c" -o "$tmp/scsi32.o"
LC_ALL=C "${READELF:-readelf}" -h "$tmp/scsi32.o" | grep -Eq 'Class:[[:space:]]+ELF32'
echo 'VirtIO-SCSI production core ELF32 compile passed'
