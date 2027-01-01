#!/bin/sh
# CPU-only VirtIO-fs/FUSE metadata fixture; no session or device access.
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
#include "virtio_fs_core.h"

static void wire(uint8_t *p, uint64_t value, size_t n)
{
	for (size_t i = 0; i < n; i++) {
		p[i] = (uint8_t)value;
		value >>= 8;
	}
}

int main(void)
{
	struct virtio_fs_config_metadata config;
	struct virtio_fs_init_metadata init;
	uint8_t cfg[VIRTIO_FS_CONFIG_BYTES] = {0};
	uint8_t reply[VIRTIO_FS_INIT_REPLY_BYTES] = {0};
	const uint64_t unique = UINT64_C(0x100000005);

	memcpy(cfg, "shared-documents", 16);
	wire(cfg + VIRTIO_FS_TAG_BYTES, 2, 4);
	assert(virtio_fs_config_decode(cfg, sizeof(cfg), &config) == 0 &&
	    config.tag_length == 16 &&
	    !memcmp(config.tag, "shared-documents", 16) &&
	    config.tag[16] == 0 && config.num_request_queues == 2);

	/* Full-length tags need no terminating NUL. The byte field
	 * remains fixed-width and its length explicit.
	 */
	memset(cfg, 'a', VIRTIO_FS_TAG_BYTES);
	wire(cfg + VIRTIO_FS_TAG_BYTES, 1, 4);
	assert(virtio_fs_config_decode(cfg, sizeof(cfg), &config) == 0 &&
	    config.tag_length == VIRTIO_FS_TAG_BYTES &&
	    config.tag[35] == 'a' && config.num_request_queues == 1);

	/* Ordinary full-length FUSE INIT metadata, with a request ID
	 * above 32 bits to test the i386 codec's exact-width decoding. */
	wire(reply, sizeof(reply), 4);
	wire(reply + 8, unique, 8);
	wire(reply + 16, 7, 4);
	wire(reply + 20, 35, 4);
	wire(reply + 24, 131072, 4);
	wire(reply + 28, 0x21, 4);
	wire(reply + 32, 12, 2);
	wire(reply + 34, 9, 2);
	wire(reply + 36, 65536, 4);
	wire(reply + 40, 1, 4);
	assert(virtio_fs_init_decode(reply, sizeof(reply), unique, &init) == 0 &&
	    init.unique == unique && init.major == 7 && init.minor == 35 &&
	    init.max_readahead == 131072 && init.flags == 0x21 &&
	    init.max_background == 12 && init.congestion_threshold == 9 &&
	    init.max_write == 65536 && init.time_gran == 1 && init.flags2 == 0);

	/* v7.36 full response supplies extended metadata only when the
	 * wire flag identifies it. Do not select or enable a feature. */
	wire(reply + 20, 36, 4);
	wire(reply + 28, UINT32_C(0x40000021), 4);
	wire(reply + 48, 1, 4);
	assert(virtio_fs_init_decode(reply, sizeof(reply), unique, &init) == 0 &&
	    init.minor == 36 && init.flags == UINT32_C(0x40000021) &&
	    init.flags2 == 1);
	/* A real peer may advertise its own maximum (7.38) while a
	 * 7.31 client negotiates the lower version, with zero flags. */
	uint32_t negotiated=0;
	wire(reply + 20, 38, 4);
	wire(reply + 28, 0, 4);
	wire(reply + 48, 0, 4);
	assert(virtio_fs_init_negotiate(reply,sizeof(reply),unique,31,&negotiated)==0 &&
	    negotiated==31);
	wire(reply + 20, 27, 4);
	assert(virtio_fs_init_negotiate(reply,sizeof(reply),unique,31,&negotiated)==0 &&
	    negotiated==27);
	wire(reply + 28, 1, 4);
	assert(virtio_fs_init_negotiate(reply,sizeof(reply),unique,31,&negotiated)==EPROTO &&
	    negotiated==27);
	wire(reply + 28, 0, 4);
	assert(virtio_fs_init_negotiate(reply,sizeof(reply)-1,unique,31,&negotiated)==EPROTO &&
	    negotiated==27);
	assert(virtio_fs_init_negotiate(reply,sizeof(reply),unique+1,31,&negotiated)==EPROTO &&
	    negotiated==27);
	wire(reply + 20, 22, 4);
	assert(virtio_fs_init_negotiate(reply,sizeof(reply),unique,31,&negotiated)==ENOTSUP &&
	    negotiated==27);
	puts("VirtIO-fs CPU-only configuration, FUSE INIT metadata and negotiation fixtures passed");
	return 0;
}
C
"${CC:-cc}" -std=c99 -Wall -Wextra -Werror -pedantic -fsanitize=undefined \
    -fno-sanitize-recover=all -I"$lib" "$tmp/test.c" \
    "$lib/virtio_fs_core.c" -o "$tmp/test"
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
    -c "$lib/virtio_fs_core.c" -o "$tmp/fs32.o"
. releasetools/virtio_verify_elf.sh
verify_elf "$tmp/fs32.o" 32 "Intel 80386"
echo 'VirtIO-fs production core ELF32 compile passed'
