#!/bin/sh
# CPU-only VirtIO sound capability fixture; no sample or device operations.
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
#include "virtio_snd_core.h"

static void wire(uint8_t *p, uint64_t value, size_t n)
{
	for (size_t i = 0; i < n; i++) {
		p[i] = (uint8_t)value;
		value >>= 8;
	}
}

int main(void)
{
	struct virtio_snd_config_metadata config;
	struct virtio_snd_pcm_metadata pcm, other;
	struct virtio_snd_pcm_common_metadata common;
	struct virtio_snd_pcm_geometry geometry;
	struct virtio_snd_pcm_duration duration;
	struct virtio_snd_pcm_frame_count count;
	struct virtio_snd_jack_metadata jack;
	struct virtio_snd_chmap_metadata chmap;
	uint8_t cfg[VIRTIO_SND_CONFIG_BYTES] = {2,0,0,0, 2,0,0,0, 2,0,0,0};
	uint8_t pcm_record[VIRTIO_SND_PCM_INFO_BYTES] = {0};
	uint8_t jack_record[VIRTIO_SND_JACK_INFO_BYTES] = {0};
	uint8_t chmap_record[VIRTIO_SND_CHMAP_INFO_BYTES] = {0};
	const uint64_t formats = (UINT64_C(1) << 5) | (UINT64_C(1) << 17) |
	    (UINT64_C(1) << 11) | (UINT64_C(1) << 15);
	const uint64_t rates = (UINT64_C(1) << 6) | (UINT64_C(1) << 7);

	assert(virtio_snd_config_decode(cfg, sizeof(cfg), &config) == 0 &&
	    config.jacks == 2 && config.streams == 2 && config.channel_maps == 2);

	/* Normal PCM capabilities only: 16/24/32-bit sample formats,
	 * 44.1/48 kHz rate flags and mono/stereo output. */
	wire(pcm_record, 1, 4);
	wire(pcm_record + 8, formats, 8);
	wire(pcm_record + 16, rates, 8);
	pcm_record[24] = VIRTIO_SND_DIRECTION_OUTPUT;
	pcm_record[25] = 1;
	pcm_record[26] = 2;
	assert(virtio_snd_pcm_decode(pcm_record, sizeof(pcm_record), &pcm) == 0 &&
	    pcm.hda_fn_nid == 1 && pcm.formats == formats && pcm.rates == rates &&
	    pcm.direction == VIRTIO_SND_DIRECTION_OUTPUT &&
	    pcm.channels_min == 1 && pcm.channels_max == 2 && pcm.features == 0);
	/* Standard stereo CD and 48 kHz sample geometry. Distinguish
	 * packed 24-bit samples from 24-bit samples stored in 32 bits. */
	assert(virtio_snd_pcm_geometry(&pcm, 2, 5, 6, &geometry) == 0 &&
	    geometry.channels == 2 && geometry.sample_bits == 16 &&
	    geometry.sample_bytes == 2 && geometry.rate_hz == 44100 &&
	    geometry.frame_bytes == 4 && geometry.bytes_per_second == 176400);
	/* Numerical counts only; no sample buffer is read or written. */
	assert(virtio_snd_pcm_frame_count(176400, geometry.frame_bytes,
	    &count) == 0 && count.whole_frames == 44100 &&
	    count.remainder_bytes == 0);
	assert(virtio_snd_pcm_frame_count(176403, geometry.frame_bytes,
	    &count) == 0 && count.whole_frames == 44100 &&
	    count.remainder_bytes == 3);
	assert(virtio_snd_pcm_frame_count(UINT64_C(0x100000003),
	    geometry.frame_bytes, &count) == 0 &&
	    count.whole_frames == UINT64_C(0x40000000) &&
	    count.remainder_bytes == 3);
	assert(virtio_snd_pcm_frame_duration(44100, geometry.rate_hz,
	    &duration) == 0 && duration.seconds == 1 &&
	    duration.nanoseconds == 0);
	assert(virtio_snd_pcm_frame_duration(1, geometry.rate_hz,
	    &duration) == 0 && duration.seconds == 0 &&
	    duration.nanoseconds == 22675);
	assert(virtio_snd_pcm_geometry(&pcm, 2, 11, 7, &geometry) == 0 &&
	    geometry.sample_bits == 24 && geometry.sample_bytes == 3 &&
	    geometry.rate_hz == 48000 && geometry.frame_bytes == 6 &&
	    geometry.bytes_per_second == 288000);
	assert(virtio_snd_pcm_frame_count(288005, geometry.frame_bytes,
	    &count) == 0 && count.whole_frames == 48000 &&
	    count.remainder_bytes == 5);
	assert(virtio_snd_pcm_frame_count(0, geometry.frame_bytes,
	    &count) == 0 && count.whole_frames == 0 &&
	    count.remainder_bytes == 0);
	assert(virtio_snd_pcm_frame_duration(120000, geometry.rate_hz,
	    &duration) == 0 && duration.seconds == 2 &&
	    duration.nanoseconds == 500000000);
	assert(virtio_snd_pcm_frame_duration(0, geometry.rate_hz,
	    &duration) == 0 && duration.seconds == 0 &&
	    duration.nanoseconds == 0);
	assert(virtio_snd_pcm_geometry(&pcm, 2, 15, 7, &geometry) == 0 &&
	    geometry.sample_bits == 24 && geometry.sample_bytes == 4 &&
	    geometry.frame_bytes == 8 && geometry.bytes_per_second == 384000);
	assert(virtio_snd_pcm_geometry(&pcm, 2, 17, 7, &geometry) == 0 &&
	    geometry.sample_bits == 32 && geometry.frame_bytes == 8 &&
	    geometry.bytes_per_second == 384000);
	/* Another ordinary stream reports stereo-only, 48 kHz,
	 * 16-bit and packed 24-bit formats. Compare representation,
	 * without selecting or routing either stream. */
	pcm_record[24] = VIRTIO_SND_DIRECTION_OUTPUT;
	pcm_record[25] = 2;
	wire(pcm_record + 8, (UINT64_C(1) << 5) |
	    (UINT64_C(1) << 11), 8);
	wire(pcm_record + 16, UINT64_C(1) << 7, 8);
	assert(virtio_snd_pcm_decode(pcm_record, sizeof(pcm_record), &other)
	    == 0);
	assert(virtio_snd_pcm_common(&pcm, &other, &common) == 0 &&
	    common.formats == ((UINT64_C(1) << 5) | (UINT64_C(1) << 11)) &&
	    common.rates == (UINT64_C(1) << 7) &&
	    common.channels_min == 2 && common.channels_max == 2);
	/* Input-direction descriptor metadata, never captured samples. */
	wire(pcm_record + 8, formats, 8);
	wire(pcm_record + 16, rates, 8);
	pcm_record[25] = 1;
	pcm_record[24] = VIRTIO_SND_DIRECTION_INPUT;
	pcm_record[26] = 1;
	assert(virtio_snd_pcm_decode(pcm_record, sizeof(pcm_record), &pcm) == 0 &&
	    pcm.direction == VIRTIO_SND_DIRECTION_INPUT &&
	    pcm.channels_min == 1 && pcm.channels_max == 1);
	/* Mono and stereo-only metadata have no common channel range. */
	assert(virtio_snd_pcm_common(&pcm, &other, &common) == ENOTSUP &&
	    common.channels_min == 2 && common.channels_max == 2);
	assert(virtio_snd_pcm_geometry(&pcm, 1, 5, 7, &geometry) == 0 &&
	    geometry.frame_bytes == 2 && geometry.bytes_per_second == 96000);
	/* A numerical counter may exceed a single 32-bit word. */
	assert(virtio_snd_pcm_frame_duration(UINT64_C(4800000000),
	    geometry.rate_hz, &duration) == 0 && duration.seconds == 100000 &&
	    duration.nanoseconds == 0);
	assert(virtio_snd_pcm_geometry(&pcm, 1, 3, 7, &geometry) == ENOTSUP &&
	    geometry.frame_bytes == 2);

	wire(jack_record, 2, 4);
	wire(jack_record + 8, UINT32_C(0x01214010), 4);
	wire(jack_record + 12, UINT32_C(0x10), 4);
	jack_record[16] = 1;
	assert(virtio_snd_jack_decode(jack_record, sizeof(jack_record), &jack) == 0 &&
	    jack.hda_fn_nid == 2 && jack.hda_reg_defconf == UINT32_C(0x01214010) &&
	    jack.hda_reg_caps == 0x10 && jack.connected && jack.features == 0);
	jack_record[16] = 0;
	assert(virtio_snd_jack_decode(jack_record, sizeof(jack_record), &jack) == 0 &&
	    !jack.connected);

	wire(chmap_record, 1, 4);
	chmap_record[4] = VIRTIO_SND_DIRECTION_OUTPUT;
	chmap_record[5] = 2;
	chmap_record[6] = 3; /* front left */
	chmap_record[7] = 4; /* front right */
	assert(virtio_snd_chmap_decode(chmap_record, sizeof(chmap_record), &chmap)
	    == 0 && chmap.hda_fn_nid == 1 && chmap.channels == 2 &&
	    chmap.direction == VIRTIO_SND_DIRECTION_OUTPUT &&
	    chmap.positions[0] == 3 && chmap.positions[1] == 4 &&
	    chmap.positions[2] == 0);
	puts("VirtIO sound CPU-only config, PCM, jack and channel-map fixtures passed");
	return 0;
}
C
"${CC:-cc}" -std=c99 -Wall -Wextra -Werror -pedantic -fsanitize=undefined \
    -fno-sanitize-recover=all -I"$lib" "$tmp/test.c" \
    "$lib/virtio_snd_core.c" -o "$tmp/test"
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
    -c "$lib/virtio_snd_core.c" -o "$tmp/snd32.o"
LC_ALL=C "${READELF:-readelf}" -h "$tmp/snd32.o" | grep -Eq 'Class:[[:space:]]+ELF32'
echo 'VirtIO sound production core ELF32 compile passed'
