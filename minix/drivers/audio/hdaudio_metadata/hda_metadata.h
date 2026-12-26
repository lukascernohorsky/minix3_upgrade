#ifndef MINIX_HDA_METADATA_H
#define MINIX_HDA_METADATA_H

#include <stdbool.h>
#include <stdint.h>

/* CPU-only observations. None of these structures is a wire or IPC ABI. */
struct hda_codec_metadata {
    uint16_t vendor_id, product_id;
    uint8_t spec_major, spec_minor, revision, stepping;
};

enum hda_group_kind {
    HDA_GROUP_UNKNOWN,
    HDA_GROUP_AUDIO,
    HDA_GROUP_VENDOR_MODEM
};

enum hda_widget_kind {
    HDA_WIDGET_OUTPUT,
    HDA_WIDGET_INPUT,
    HDA_WIDGET_MIXER,
    HDA_WIDGET_SELECTOR,
    HDA_WIDGET_PIN,
    HDA_WIDGET_POWER,
    HDA_WIDGET_VOLUME_KNOB,
    HDA_WIDGET_BEEP,
    HDA_WIDGET_VENDOR,
    HDA_WIDGET_UNKNOWN
};

enum hda_widget_feature {
    HDA_WIDGET_INPUT_AMP = 1U << 1,
    HDA_WIDGET_OUTPUT_AMP = 1U << 2,
    HDA_WIDGET_AMP_OVERRIDE = 1U << 3,
    HDA_WIDGET_FORMAT_OVERRIDE = 1U << 4,
    HDA_WIDGET_STRIPE = 1U << 5,
    HDA_WIDGET_PROCESSING = 1U << 6,
    HDA_WIDGET_UNSOLICITED = 1U << 7,
    HDA_WIDGET_CONNECTION_LIST = 1U << 8,
    HDA_WIDGET_DIGITAL = 1U << 9,
    HDA_WIDGET_POWER_CONTROL = 1U << 10,
    HDA_WIDGET_LR_SWAP = 1U << 11,
    HDA_WIDGET_CONTENT_PROTECTION = 1U << 12
};

struct hda_group_metadata {
    enum hda_group_kind kind;
    uint8_t raw_type;
};

struct hda_widget_metadata {
    enum hda_widget_kind kind;
    uint8_t raw_type;
    uint8_t advertised_channels;
    uint8_t delay_code;
    uint16_t features;
};

bool hda_metadata_codec(uint32_t vendor_word, uint32_t revision_word,
    struct hda_codec_metadata *metadata);
struct hda_group_metadata hda_metadata_group(uint32_t type_word);
struct hda_widget_metadata hda_metadata_widget(uint32_t capabilities_word);

#define HDA_FORMAT_RATE_MAX 12U
#define HDA_FORMAT_WIDTH_MAX 5U

enum hda_stream_format {
    HDA_STREAM_PCM = 1U << 0,
    HDA_STREAM_FLOAT32 = 1U << 1,
    HDA_STREAM_AC3 = 1U << 2
};

/* Independently advertised frequency, width and encoding observations.
 * Lists are ascending; only the first count elements are present.
 * Widths are sample bits, not container bytes or stream combinations. */
struct hda_format_metadata {
    uint32_t rates[HDA_FORMAT_RATE_MAX];
    uint8_t widths[HDA_FORMAT_WIDTH_MAX];
    uint8_t rate_count, width_count, stream_formats;
};

struct hda_format_metadata hda_metadata_format(uint32_t pcm_word,
    uint32_t stream_word);

/* Independently supplied parent and converter advertisement words. */
struct hda_format_observation {
    bool available;
    uint32_t pcm_word, stream_word;
};

/* Intersection of independently advertised lists from two known sources.
 * Availability is distinct from an observed empty intersection. The result
 * does not establish a simultaneously supported stream combination. */
struct hda_common_format_metadata {
    bool available;
    struct hda_format_metadata format;
};
struct hda_common_format_metadata hda_metadata_common_format(
    struct hda_format_observation first, struct hda_format_observation second);

enum hda_format_origin {
    HDA_FORMAT_ORIGIN_UNKNOWN,
    HDA_FORMAT_ORIGIN_GROUP,
    HDA_FORMAT_ORIGIN_WIDGET
};

struct hda_converter_format_metadata {
    enum hda_format_origin origin;
    struct hda_format_metadata format;
};

struct hda_converter_format_metadata hda_metadata_converter_format(
    uint32_t capabilities_word, struct hda_format_observation group,
    struct hda_format_observation widget);

/* Advertised pin capabilities, not sensed plug state or configured routes. */
enum hda_pin_feature {
    HDA_PIN_IMPEDANCE = 1U << 0,
    HDA_PIN_TRIGGER_REQUIRED = 1U << 1,
    HDA_PIN_PRESENCE_DETECT = 1U << 2,
    HDA_PIN_HEADPHONE_DRIVE = 1U << 3,
    HDA_PIN_OUTPUT = 1U << 4,
    HDA_PIN_INPUT = 1U << 5,
    HDA_PIN_BALANCED_IO = 1U << 6,
    HDA_PIN_HDMI = 1U << 7,
    HDA_PIN_EAPD = 1U << 16,
    HDA_PIN_DISPLAYPORT = 1U << 24,
    HDA_PIN_HIGH_BIT_RATE = 1U << 27
};

struct hda_pin_metadata {
    uint32_t features;
    uint8_t raw_vref_capabilities;
};

struct hda_pin_metadata hda_metadata_pin(uint32_t pin_capabilities_word);

/* Passive known/applicable amplifier descriptor only. A zero capability
 * word advertises one nominal level. This does not indicate current gain,
 * hardware presence, or mute state. Step is in quarter-decibel units. */
struct hda_amp_metadata {
    uint8_t zero_db_offset, level_count, step_quarter_db;
    bool mute_capable;
};
struct hda_amp_metadata hda_metadata_amp(uint32_t capabilities_word);

/* Nominal absolute bounds require a multi-level advertised gain range
 * with a valid zero-dB position. Fixed gain does not imply zero dB. */
struct hda_amp_gain_bounds {
    bool known;
    int16_t min_quarter_db, max_quarter_db;
};
struct hda_amp_gain_bounds hda_metadata_amp_bounds(const struct hda_amp_metadata *);

/* Nominal gain of one advertised multi-level index, not live volume. */
struct hda_amp_gain {
    bool known;
    int16_t quarter_db;
};
struct hda_amp_gain hda_metadata_amp_gain_at(const struct hda_amp_metadata *, uint32_t index);

/* Select an already observed input or output advertisement. Absence of
 * the capability is distinct from an unavailable required observation. */
enum hda_amp_direction { HDA_AMP_INPUT, HDA_AMP_OUTPUT };
enum hda_amp_origin {
    HDA_AMP_ORIGIN_UNKNOWN, HDA_AMP_ORIGIN_ABSENT,
    HDA_AMP_ORIGIN_GROUP, HDA_AMP_ORIGIN_WIDGET
};
struct hda_amp_observation {
    bool available;
    uint32_t word;
};
struct hda_widget_amp_metadata {
    enum hda_amp_origin origin;
    struct hda_amp_metadata amp;
};
struct hda_widget_amp_metadata hda_metadata_widget_amp(uint32_t,
    enum hda_amp_direction, struct hda_amp_observation, struct hda_amp_observation);

/* Configuration Default word supplied for a pin, distinct from pin
 * capabilities or live presence. Raw descriptive fields only. */
enum hda_pin_connectivity {
    HDA_PIN_CONNECTIVITY_JACK, HDA_PIN_CONNECTIVITY_NONE,
    HDA_PIN_CONNECTIVITY_FIXED, HDA_PIN_CONNECTIVITY_BOTH
};
struct hda_pin_configuration {
    enum hda_pin_connectivity connectivity;
    uint8_t location, default_device, connection_type, color, misc, association, sequence;
};
struct hda_pin_configuration hda_metadata_pin_configuration(uint32_t word);

#endif
