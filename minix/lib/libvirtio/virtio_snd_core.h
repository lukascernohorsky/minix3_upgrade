/*
 * CPU-only modern VirtIO sound configuration and capability metadata.
 * MINIX BSD license. No sound capture, playback or control operations.
 */
#ifndef MINIX_LIBVIRTIO_SND_CORE_H
#define MINIX_LIBVIRTIO_SND_CORE_H

#include <stddef.h>
#include <stdint.h>

#define VIRTIO_SND_CONFIG_BYTES 12U
#define VIRTIO_SND_PCM_INFO_BYTES 32U
#define VIRTIO_SND_JACK_INFO_BYTES 24U
#define VIRTIO_SND_CHMAP_INFO_BYTES 24U
#define VIRTIO_SND_CHMAP_MAX_CHANNELS 18U
#define VIRTIO_SND_DIRECTION_OUTPUT 0U
#define VIRTIO_SND_DIRECTION_INPUT 1U

struct virtio_snd_config_metadata {
	uint32_t jacks, streams, channel_maps;
};

struct virtio_snd_pcm_metadata {
	uint32_t hda_fn_nid, features;
	uint64_t formats, rates;
	uint8_t direction, channels_min, channels_max;
};

struct virtio_snd_jack_metadata {
	uint32_t hda_fn_nid, features, hda_reg_defconf, hda_reg_caps;
	int connected;
};

struct virtio_snd_chmap_metadata {
	uint32_t hda_fn_nid;
	uint8_t direction, channels;
	uint8_t positions[VIRTIO_SND_CHMAP_MAX_CHANNELS];
};

/*
 * Arithmetic metadata for an advertised linear integer PCM combination.
 * Physical sample bytes may differ from valid sample bits (e.g. 24/32).
 * It is not a buffer sizing policy, device parameter selection, playback
 * or capture operation. The result is only arithmetic, and authorization
 * and device configuration remain outside this helper.
 */
struct virtio_snd_pcm_geometry {
	uint8_t channels, sample_bits, sample_bytes;
	uint32_t rate_hz, frame_bytes;
	uint64_t bytes_per_second;
};

/* Format and frame-rate IDs are from VirtIO 1.3, section 5.14.6.6.2.
 * Compressed/floating/digital formats are outside this helper's scope.
 * On error output remains unchanged, and caller objects must not overlap.
 */
int virtio_snd_pcm_geometry(const struct virtio_snd_pcm_metadata *,
    uint8_t, uint8_t, uint8_t, struct virtio_snd_pcm_geometry *);

/*
 * Numerical decomposition of a byte count using a nonzero frame size.
 * Reports the exact whole frames and remainder without accessing any
 * bytes or imposing a buffer/transfer policy. No device or stream
 * operation, padding, rounding up or sample processing.
 */
struct virtio_snd_pcm_frame_count {
	uint64_t whole_frames;
	uint32_t remainder_bytes;
};

int virtio_snd_pcm_frame_count(uint64_t, uint32_t,
    struct virtio_snd_pcm_frame_count *);

/*
 * Numerical media duration of a frame count at a nonzero frame rate.
 * Keep whole seconds separate so a long count need not be represented
 * as a single nanosecond quantity. Fractional nanoseconds round down.
 * No scheduler deadline, timing of an actual device, or playback command.
 * Output is unmodified on failure.
 */
struct virtio_snd_pcm_duration {
	uint64_t seconds;
	uint32_t nanoseconds;
};

int virtio_snd_pcm_frame_duration(uint64_t, uint32_t,
    struct virtio_snd_pcm_duration *);

/*
 * Intersection of two advertised linear-integer PCM metadata sets.
 * Only format/rate IDs known to the geometry helper are reported.
 * This is a descriptive common range, not a chosen format, device
 * feature negotiation, signal route or authority to use either stream.
 * Directions may differ: only media representation is compared.
 * On failure (including no common combination), output is unmodified.
 */
struct virtio_snd_pcm_common_metadata {
	uint64_t formats, rates;
	uint8_t channels_min, channels_max;
};

int virtio_snd_pcm_common(const struct virtio_snd_pcm_metadata *,
    const struct virtio_snd_pcm_metadata *,
    struct virtio_snd_pcm_common_metadata *);

/*
 * Decode an independently obtained coherent modern little-endian base
 * config snapshot or one independently completed PCM/jack/chmap info
 * record. Caller owns the transport identity, selected item/status,
 * feature negotiation and completion checks. Metadata is not a
 * capability authorization, sample format selection or allocation bound.
 * No request construction, optional controls, sample/event processing,
 * device access, playback or capture. Output only on success; input
 * and output must not overlap.
 */
int virtio_snd_config_decode(const uint8_t *, size_t,
    struct virtio_snd_config_metadata *);
int virtio_snd_pcm_decode(const uint8_t *, size_t,
    struct virtio_snd_pcm_metadata *);
int virtio_snd_jack_decode(const uint8_t *, size_t,
    struct virtio_snd_jack_metadata *);
int virtio_snd_chmap_decode(const uint8_t *, size_t,
    struct virtio_snd_chmap_metadata *);

#endif
