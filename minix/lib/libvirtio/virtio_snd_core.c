/* CPU-only VirtIO sound configuration and capability metadata. MINIX BSD license. */
#include <errno.h>
#include <string.h>

#include "virtio_snd_core.h"

static uint32_t
le32(const uint8_t *p)
{
	return (uint32_t)p[0] | (uint32_t)p[1] << 8 |
	    (uint32_t)p[2] << 16 | (uint32_t)p[3] << 24;
}

static uint64_t
le64(const uint8_t *p)
{
	return (uint64_t)le32(p) | (uint64_t)le32(p + 4) << 32;
}

static int
direction_ok(uint8_t direction)
{
	return direction == VIRTIO_SND_DIRECTION_OUTPUT ||
	    direction == VIRTIO_SND_DIRECTION_INPUT;
}

int
virtio_snd_config_decode(const uint8_t *p, size_t len,
    struct virtio_snd_config_metadata *config)
{
	struct virtio_snd_config_metadata result;

	if (p == NULL || config == NULL || len != VIRTIO_SND_CONFIG_BYTES)
		return EINVAL;

	/* Optional mixer/control count belongs to a separately negotiated
	 * feature and is not interpreted in this base-config decoder. */
	result.jacks = le32(p);
	result.streams = le32(p + 4);
	result.channel_maps = le32(p + 8);
	*config = result;
	return 0;
}

int
virtio_snd_pcm_decode(const uint8_t *p, size_t len,
    struct virtio_snd_pcm_metadata *pcm)
{
	struct virtio_snd_pcm_metadata result;

	if (p == NULL || pcm == NULL || len != VIRTIO_SND_PCM_INFO_BYTES)
		return EINVAL;

	memset(&result, 0, sizeof(result));
	result.hda_fn_nid = le32(p);
	result.features = le32(p + 4);
	result.formats = le64(p + 8);
	result.rates = le64(p + 16);
	result.direction = p[24];
	result.channels_min = p[25];
	result.channels_max = p[26];
	if (!direction_ok(result.direction) || result.channels_min == 0 ||
	    result.channels_min > result.channels_max)
		return EINVAL;

	*pcm = result;
	return 0;
}

int
virtio_snd_jack_decode(const uint8_t *p, size_t len,
    struct virtio_snd_jack_metadata *jack)
{
	struct virtio_snd_jack_metadata result;

	if (p == NULL || jack == NULL || len != VIRTIO_SND_JACK_INFO_BYTES)
		return EINVAL;

	memset(&result, 0, sizeof(result));
	result.hda_fn_nid = le32(p);
	result.features = le32(p + 4);
	result.hda_reg_defconf = le32(p + 8);
	result.hda_reg_caps = le32(p + 12);
	if (p[16] > 1)
		return EINVAL;
	result.connected = p[16] != 0;

	*jack = result;
	return 0;
}

int
virtio_snd_chmap_decode(const uint8_t *p, size_t len,
    struct virtio_snd_chmap_metadata *chmap)
{
	struct virtio_snd_chmap_metadata result;

	if (p == NULL || chmap == NULL || len != VIRTIO_SND_CHMAP_INFO_BYTES)
		return EINVAL;

	memset(&result, 0, sizeof(result));
	result.hda_fn_nid = le32(p);
	result.direction = p[4];
	result.channels = p[5];
	if (!direction_ok(result.direction) || result.channels == 0 ||
	    result.channels > sizeof(result.positions))
		return EINVAL;
	memcpy(result.positions, p + 6, result.channels);

	*chmap = result;
	return 0;
}

/* Linear integer format ID (valid bits, physical bytes).
 * The first three IDs are compressed/companded, not linear PCM.
 */
static const struct {
	uint8_t bits, bytes;
} pcm_formats[] = {
	{0, 0}, {0, 0}, {0, 0}, {8, 1}, {8, 1},
	{16, 2}, {16, 2}, {18, 3}, {18, 3}, {20, 3},
	{20, 3}, {24, 3}, {24, 3}, {20, 4}, {20, 4},
	{24, 4}, {24, 4}, {32, 4}, {32, 4}
};
static const uint32_t pcm_rates[] = {
	5512, 8000, 11025, 16000, 22050, 32000, 44100,
	48000, 64000, 88200, 96000, 176400, 192000, 384000
};

int
virtio_snd_pcm_geometry(const struct virtio_snd_pcm_metadata *pcm,
    uint8_t channels, uint8_t format, uint8_t rate,
    struct virtio_snd_pcm_geometry *geometry)
{
	struct virtio_snd_pcm_geometry result;

	if (pcm == NULL || geometry == NULL || !direction_ok(pcm->direction) ||
	    channels == 0 || channels < pcm->channels_min ||
	    channels > pcm->channels_max)
		return EINVAL;

	if (format >= sizeof(pcm_formats) / sizeof(pcm_formats[0]) ||
	    rate >= sizeof(pcm_rates) / sizeof(pcm_rates[0]) ||
	    pcm_formats[format].bytes == 0)
		return ENOTSUP;
	if (!(pcm->formats & (UINT64_C(1) << format)) ||
	    !(pcm->rates & (UINT64_C(1) << rate)))
		return ENOTSUP;

	memset(&result, 0, sizeof(result));
	result.channels = channels;
	result.sample_bits = pcm_formats[format].bits;
	result.sample_bytes = pcm_formats[format].bytes;
	result.rate_hz = pcm_rates[rate];
	result.frame_bytes = (uint32_t)channels * result.sample_bytes;
	result.bytes_per_second = (uint64_t)result.frame_bytes * result.rate_hz;
	*geometry = result;
	return 0;
}

int
virtio_snd_pcm_frame_duration(uint64_t frames, uint32_t rate_hz,
    struct virtio_snd_pcm_duration *duration)
{
	struct virtio_snd_pcm_duration result;
	uint64_t remainder;

	if (duration == NULL || rate_hz == 0)
		return EINVAL;

	result.seconds = frames / rate_hz;
	remainder = frames % rate_hz;
	/* The remainder is less than the 32-bit rate, hence its
	 * conversion to fractional nanoseconds fits in uint64_t.
	 */
	result.nanoseconds = (uint32_t)((remainder * UINT64_C(1000000000)) /
	    rate_hz);
	*duration = result;
	return 0;
}

int
virtio_snd_pcm_common(const struct virtio_snd_pcm_metadata *a,
    const struct virtio_snd_pcm_metadata *b,
    struct virtio_snd_pcm_common_metadata *common)
{
	struct virtio_snd_pcm_common_metadata result;
	uint64_t linear_formats = 0, known_rates = 0;

	if (a == NULL || b == NULL || common == NULL ||
	    !direction_ok(a->direction) || !direction_ok(b->direction) ||
	    a->channels_min == 0 || a->channels_min > a->channels_max ||
	    b->channels_min == 0 || b->channels_min > b->channels_max)
		return EINVAL;

	/* Use exactly the identifiers with known geometry. Raw advertised
	 * feature bits and device directions are not merged or negotiated.
	 */
	for (size_t i = 0; i < sizeof(pcm_formats) / sizeof(pcm_formats[0]); i++) {
		if (pcm_formats[i].bytes != 0)
			linear_formats |= UINT64_C(1) << i;
	}
	for (size_t i = 0; i < sizeof(pcm_rates) / sizeof(pcm_rates[0]); i++)
		known_rates |= UINT64_C(1) << i;

	memset(&result, 0, sizeof(result));
	result.formats = a->formats & b->formats & linear_formats;
	result.rates = a->rates & b->rates & known_rates;
	result.channels_min = a->channels_min > b->channels_min ?
	    a->channels_min : b->channels_min;
	result.channels_max = a->channels_max < b->channels_max ?
	    a->channels_max : b->channels_max;
	if (result.formats == 0 || result.rates == 0 ||
	    result.channels_min > result.channels_max)
		return ENOTSUP;

	*common = result;
	return 0;
}

int
virtio_snd_pcm_frame_count(uint64_t bytes, uint32_t frame_bytes,
    struct virtio_snd_pcm_frame_count *count)
{
	struct virtio_snd_pcm_frame_count result;

	if (count == NULL || frame_bytes == 0)
		return EINVAL;

	result.whole_frames = bytes / frame_bytes;
	result.remainder_bytes = (uint32_t)(bytes % frame_bytes);
	*count = result;
	return 0;
}
