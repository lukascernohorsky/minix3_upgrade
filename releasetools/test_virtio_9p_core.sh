#!/bin/sh
# CPU-only 9P2000.L metadata wire fixture; no server or device access.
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
#include "virtio_9p_core.h"

static void wire(uint8_t *p, uint64_t value, size_t n)
{
	for (size_t i = 0; i < n; i++) {
		p[i] = (uint8_t)value;
		value >>= 8;
	}
}

int main(void)
{
	uint8_t frame[VIRTIO_9P_GETATTR_REPLY_BYTES], req[32];
	struct virtio_9p_metadata meta;
	struct virtio_9p_file_summary summary;
	struct virtio_9p_time_metadata times;
	uint32_t negotiated;
	size_t written;
	static const uint8_t version_request[] = {
		21,0,0,0,100,255,255,0,32,0,0,8,0,'9','P','2','0','0','0','.','L'
	};
	static const uint8_t getattr_request[] = {
		19,0,0,0,24,7,0,1,0,0,0,15,7,0,0,0,0,0,0
	};

	memset(req, 0xcc, sizeof(req));
	assert(virtio_9p_version_request(req, sizeof(req), 8192, &written) == 0 &&
	    written == sizeof(version_request) &&
	    !memcmp(req, version_request, written) && req[written] == 0xcc);
	memcpy(frame, version_request, sizeof(version_request));
	frame[4] = 101;
	wire(frame + 7, 4096, 4);
	assert(virtio_9p_version_reply(frame, 21, 8192, &negotiated) == 0 &&
	    negotiated == 4096);
	/* A different version is a normal unsupported negotiation outcome. */
	frame[20] = 'u';
	assert(virtio_9p_version_reply(frame, 21, 8192, &negotiated) == ENOTSUP &&
	    negotiated == 4096);

	assert(virtio_9p_getattr_request(req, sizeof(req), negotiated, 7, 1,
	    &written) == 0 && written == sizeof(getattr_request) &&
	    !memcmp(req, getattr_request, written));
	/* Ordinary metadata response fixture. Include a file exceeding
	 * 4 GiB so the target ABI cannot silently truncate byte lengths.
	 */
	memset(frame, 0, sizeof(frame));
	wire(frame, sizeof(frame), 4);
	frame[4] = 25;
	wire(frame + 5, 7, 2);
	wire(frame + 7, VIRTIO_9P_METADATA_MASK, 8);
	frame[15] = 0;
	wire(frame + 16, 11, 4);
	wire(frame + 20, UINT64_C(0x100000021), 8);
	wire(frame + 28, 0100644, 4);
	wire(frame + 32, 1000, 4);
	wire(frame + 36, 1001, 4);
	wire(frame + 40, 1, 8);
	wire(frame + 56, UINT64_C(0x140000000), 8);
	wire(frame + 64, 4096, 8);
	wire(frame + 72, UINT64_C(0xa00000), 8);
	assert(virtio_9p_getattr_reply(frame, sizeof(frame), negotiated, 7,
	    &meta) == 0);
	assert(meta.valid == VIRTIO_9P_METADATA_MASK &&
	    meta.qid_type == 0 && meta.qid_version == 11 &&
	    meta.qid_path == UINT64_C(0x100000021) &&
	    meta.mode == 0100644 && meta.uid == 1000 && meta.gid == 1001 &&
	    meta.nlink == 1 && meta.size == UINT64_C(0x140000000) &&
	    meta.blksize == 4096 && meta.blocks == UINT64_C(0xa00000));
	assert(virtio_9p_metadata_summary(&meta, &summary) == 0 &&
	    summary.mode_present && summary.kind == VIRTIO_9P_KIND_REGULAR &&
	    summary.size_present && summary.reported_size == UINT64_C(0x140000000));
	/* Server can return a subset. Absent metadata is not exposed. */
	wire(frame + 7, VIRTIO_9P_STAT_MODE | VIRTIO_9P_STAT_SIZE, 8);
	assert(virtio_9p_getattr_reply(frame, sizeof(frame), negotiated, 7,
	    &meta) == 0 &&
	    meta.valid == (VIRTIO_9P_STAT_MODE | VIRTIO_9P_STAT_SIZE) &&
	    meta.mode == 0100644 && meta.size == UINT64_C(0x140000000) &&
	    meta.uid == 0 && meta.gid == 0 && meta.nlink == 0 &&
	    meta.blksize == 0 && meta.blocks == 0);
	/* Ordinary descriptive directory metadata with no reported size. */
	wire(frame + 7, VIRTIO_9P_STAT_MODE, 8);
	wire(frame + 28, 0040755, 4);
	assert(virtio_9p_getattr_reply(frame, sizeof(frame), negotiated, 7,
	    &meta) == 0);
	assert(virtio_9p_metadata_summary(&meta, &summary) == 0 &&
	    summary.mode_present && summary.kind == VIRTIO_9P_KIND_DIRECTORY &&
	    !summary.size_present && summary.reported_size == 0);
	/* Symlink type is only a label: no target is read or resolved. */
	wire(frame + 28, 0120777, 4);
	assert(virtio_9p_getattr_reply(frame, sizeof(frame), negotiated, 7,
	    &meta) == 0);
	assert(virtio_9p_metadata_summary(&meta, &summary) == 0 &&
	    summary.kind == VIRTIO_9P_KIND_SYMLINK && !summary.size_present);
	/* A reported zero length is distinct from an absent length. */
	wire(frame + 7, VIRTIO_9P_STAT_SIZE, 8);
	wire(frame + 56, 0, 8);
	assert(virtio_9p_getattr_reply(frame, sizeof(frame), negotiated, 7,
	    &meta) == 0);
	assert(virtio_9p_metadata_summary(&meta, &summary) == 0 &&
	    !summary.mode_present && summary.kind == VIRTIO_9P_KIND_UNKNOWN &&
	    summary.size_present && summary.reported_size == 0);
	/* Already supplied time metadata. The existing request mask stays
	 * unchanged; only the CPU-owned response fields are interpreted. */
	wire(frame + 7, VIRTIO_9P_TIME_ACCESS | VIRTIO_9P_TIME_MODIFY |
	    VIRTIO_9P_TIME_CHANGE | VIRTIO_9P_TIME_BIRTH, 8);
	wire(frame + 80, UINT64_C(1700000000), 8);
	wire(frame + 88, 123456789, 8);
	wire(frame + 96, UINT64_C(2200000000), 8);
	wire(frame + 104, 0, 8);
	wire(frame + 112, UINT64_C(2200000001), 8);
	wire(frame + 120, 999999999, 8);
	wire(frame + 128, UINT64_C(1600000000), 8);
	wire(frame + 136, 500000000, 8);
	assert(virtio_9p_getattr_times_reply(frame, sizeof(frame), negotiated, 7,
	    &times) == 0 &&
	    times.valid == (VIRTIO_9P_TIME_ACCESS | VIRTIO_9P_TIME_MODIFY |
	    VIRTIO_9P_TIME_CHANGE | VIRTIO_9P_TIME_BIRTH) &&
	    times.access.seconds_wire == UINT64_C(1700000000) &&
	    times.access.nanoseconds == 123456789 &&
	    times.modify.seconds_wire == UINT64_C(2200000000) &&
	    times.modify.nanoseconds == 0 &&
	    times.change.seconds_wire == UINT64_C(2200000001) &&
	    times.change.nanoseconds == 999999999 &&
	    times.birth.seconds_wire == UINT64_C(1600000000) &&
	    times.birth.nanoseconds == 500000000);
	/* A normal subset omits optional fields, not fabricated times. */
	wire(frame + 7, VIRTIO_9P_TIME_MODIFY, 8);
	assert(virtio_9p_getattr_times_reply(frame, sizeof(frame), negotiated, 7,
	    &times) == 0 && times.valid == VIRTIO_9P_TIME_MODIFY &&
	    times.modify.seconds_wire == UINT64_C(2200000000) &&
	    times.access.seconds_wire == 0 && times.birth.seconds_wire == 0 &&
	    times.change.nanoseconds == 0);
	puts("VirtIO 9P2000.L CPU-only version and metadata fixtures passed");
	return 0;
}
C
"${CC:-cc}" -std=c99 -Wall -Wextra -Werror -pedantic -fsanitize=undefined \
    -fno-sanitize-recover=all -I"$lib" "$tmp/test.c" \
    "$lib/virtio_9p_core.c" -o "$tmp/test"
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
    -c "$lib/virtio_9p_core.c" -o "$tmp/9p32.o"
LC_ALL=C "${READELF:-readelf}" -h "$tmp/9p32.o" | grep -Eq 'Class:[[:space:]]+ELF32'
echo 'VirtIO 9P production core ELF32 compile passed'
