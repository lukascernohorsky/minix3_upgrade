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

#endif
