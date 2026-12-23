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
