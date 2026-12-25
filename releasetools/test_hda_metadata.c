#include <assert.h>
#include <stdio.h>
#include "hda_metadata.h"

int
main(void)
{
    struct hda_codec_metadata codec;
    struct hda_group_metadata group;
    struct hda_widget_metadata widget;
    struct hda_format_metadata format;
    struct hda_pin_metadata pin;
    static const uint32_t expected_rates[] = {
        8000, 11025, 16000, 22050, 32000, 44100,
        48000, 88200, 96000, 176400, 192000, 384000
    };
    static const uint8_t expected_widths[] = { 8, 16, 20, 24, 32 };
    static const enum hda_widget_kind expected[] = {
        HDA_WIDGET_OUTPUT, HDA_WIDGET_INPUT, HDA_WIDGET_MIXER,
        HDA_WIDGET_SELECTOR, HDA_WIDGET_PIN, HDA_WIDGET_POWER,
        HDA_WIDGET_VOLUME_KNOB, HDA_WIDGET_BEEP
    };

    /* Illustrative codec identity, not a physical Eee observation. */
    assert(hda_metadata_codec(0x10ec0269U, 0x00100203U, &codec));
    assert(codec.vendor_id == 0x10ec && codec.product_id == 0x0269);
    assert(codec.spec_major == 1 && codec.spec_minor == 0);
    assert(codec.revision == 2 && codec.stepping == 3);

    group = hda_metadata_group(1);
    assert(group.kind == HDA_GROUP_AUDIO && group.raw_type == 1);
    group = hda_metadata_group(2);
    assert(group.kind == HDA_GROUP_VENDOR_MODEM && group.raw_type == 2);
    group = hda_metadata_group(3);
    assert(group.kind == HDA_GROUP_UNKNOWN && group.raw_type == 3);

    for (uint32_t t = 0; t < 8; ++t) {
        widget = hda_metadata_widget(t << 20);
        assert(widget.kind == expected[t] && widget.raw_type == t);
        assert(widget.advertised_channels == 1 && widget.features == 0);
    }
    widget = hda_metadata_widget(0x00f00000U);
    assert(widget.kind == HDA_WIDGET_VENDOR && widget.raw_type == 15);
    widget = hda_metadata_widget(0x00800000U);
    assert(widget.kind == HDA_WIDGET_UNKNOWN && widget.raw_type == 8);

    /* A stereo analog output with an amplifier and a connection list. */
    widget = hda_metadata_widget(0x00030105U);
    assert(widget.kind == HDA_WIDGET_OUTPUT && widget.advertised_channels == 2);
    assert(widget.delay_code == 3);
    assert(widget.features == (HDA_WIDGET_OUTPUT_AMP | HDA_WIDGET_CONNECTION_LIST));

    /* Example six-channel converter with digital and format override flags. */
    widget = hda_metadata_widget(0x00004211U);
    assert(widget.kind == HDA_WIDGET_OUTPUT && widget.advertised_channels == 6);
    assert(widget.features == (HDA_WIDGET_DIGITAL | HDA_WIDGET_FORMAT_OVERRIDE));
    for (uint32_t channel = 1; channel <= 16; ++channel) {
        uint32_t count = channel - 1;
        widget = hda_metadata_widget(((count >> 1) << 13) | (count & 1U));
        assert(widget.advertised_channels == channel);
    }

    /* Common 44.1/48/96 kHz, 16/24-bit converter advertisement. */
    format = hda_metadata_format((1U << 5) | (1U << 6) | (1U << 8) |
        (1U << 17) | (1U << 19), HDA_STREAM_PCM);
    assert(format.rate_count == 3 && format.width_count == 2);
    assert(format.rates[0] == 44100 && format.rates[1] == 48000);
    assert(format.rates[2] == 96000 && format.widths[0] == 16);
    assert(format.widths[1] == 24 && format.stream_formats == HDA_STREAM_PCM);

    /* Each standard rate and depth bit is observed independently. */
    for (unsigned int i = 0; i < HDA_FORMAT_RATE_MAX; i++) {
        format = hda_metadata_format(UINT32_C(1) << i, HDA_STREAM_PCM);
        assert(format.rate_count == 1 && format.rates[0] == expected_rates[i]);
        assert(format.width_count == 0);
    }
    for (unsigned int i = 0; i < HDA_FORMAT_WIDTH_MAX; i++) {
        format = hda_metadata_format(UINT32_C(1) << (16U + i), HDA_STREAM_PCM);
        assert(format.width_count == 1 && format.widths[0] == expected_widths[i]);
        assert(format.rate_count == 0);
    }

    format = hda_metadata_format(0x001f0fffU,
        HDA_STREAM_PCM | HDA_STREAM_FLOAT32 | HDA_STREAM_AC3);
    assert(format.rate_count == HDA_FORMAT_RATE_MAX);
    assert(format.width_count == HDA_FORMAT_WIDTH_MAX);
    for (unsigned int i = 0; i < HDA_FORMAT_RATE_MAX; i++)
        assert(format.rates[i] == expected_rates[i]);
    for (unsigned int i = 0; i < HDA_FORMAT_WIDTH_MAX; i++)
        assert(format.widths[i] == expected_widths[i]);
    assert(format.stream_formats ==
        (HDA_STREAM_PCM | HDA_STREAM_FLOAT32 | HDA_STREAM_AC3));

    /* Non-PCM advertisement remains distinct from integer PCM. */
    format = hda_metadata_format((1U << 6) | (1U << 20), HDA_STREAM_FLOAT32);
    assert(format.stream_formats == HDA_STREAM_FLOAT32 &&
        format.rates[0] == 48000 && format.widths[0] == 32);
    /* Independently supplied static function-group and converter words. */
    {
        const struct hda_format_observation group_obs = {
            true, (1U << 5) | (1U << 6) | (1U << 17), HDA_STREAM_PCM
        };
        const struct hda_format_observation widget_obs = {
            true, (1U << 8) | (1U << 19), HDA_STREAM_PCM
        };
        const struct hda_format_observation absent = {false, 0, 0};
        const struct hda_format_observation empty = {true, 0, 0};
        struct hda_converter_format_metadata result;
        for (unsigned int t = 0; t < 2; ++t) {
            uint32_t type = t << 20;
            result = hda_metadata_converter_format(type, group_obs, widget_obs);
            assert(result.origin == HDA_FORMAT_ORIGIN_GROUP);
            assert(result.format.rate_count == 2 && result.format.width_count == 1);
            assert(result.format.rates[0] == 44100 && result.format.rates[1] == 48000);
            assert(result.format.widths[0] == 16 && result.format.stream_formats == HDA_STREAM_PCM);
            result = hda_metadata_converter_format(type | HDA_WIDGET_FORMAT_OVERRIDE,
                absent, widget_obs);
            assert(result.origin == HDA_FORMAT_ORIGIN_WIDGET);
            assert(result.format.rate_count == 1 && result.format.width_count == 1);
            assert(result.format.rates[0] == 96000 && result.format.widths[0] == 24);
            result = hda_metadata_converter_format(type, absent, widget_obs);
            assert(result.origin == HDA_FORMAT_ORIGIN_UNKNOWN);
            assert(result.format.rate_count == 0 && result.format.width_count == 0);
            result = hda_metadata_converter_format(type | HDA_WIDGET_FORMAT_OVERRIDE,
                group_obs, absent);
            assert(result.origin == HDA_FORMAT_ORIGIN_UNKNOWN);
            assert(result.format.rate_count == 0 && result.format.width_count == 0);
            result = hda_metadata_converter_format(type, empty, widget_obs);
            assert(result.origin == HDA_FORMAT_ORIGIN_GROUP);
            assert(result.format.rate_count == 0 && result.format.width_count == 0);
        }
        for (unsigned int t = 2; t < 16; ++t) {
            for (unsigned int ov = 0; ov < 2; ++ov) {
                result = hda_metadata_converter_format((t << 20) |
                    (ov ? HDA_WIDGET_FORMAT_OVERRIDE : 0), group_obs, widget_obs);
                assert(result.origin == HDA_FORMAT_ORIGIN_UNKNOWN);
                assert(result.format.rate_count == 0 && result.format.width_count == 0);
            }
        }
    }

    /* Illustrative analog headphone jack: drive, output and presence
     * capability are independent of whether a plug is attached. */
    pin = hda_metadata_pin(0x0000001cU);
    assert(pin.features == (HDA_PIN_HEADPHONE_DRIVE | HDA_PIN_OUTPUT |
        HDA_PIN_PRESENCE_DETECT) && pin.raw_vref_capabilities == 0);

    /* A microphone input with an advertised VRef bitmap. */
    pin = hda_metadata_pin(0x00002424U);
    assert(pin.features == (HDA_PIN_INPUT | HDA_PIN_PRESENCE_DETECT));
    assert(pin.raw_vref_capabilities == 0x24);

    pin = hda_metadata_pin(0x09010080U);
    assert(pin.features == (HDA_PIN_HDMI | HDA_PIN_EAPD |
        HDA_PIN_DISPLAYPORT | HDA_PIN_HIGH_BIT_RATE));
    assert(pin.raw_vref_capabilities == 0);

    pin = hda_metadata_pin(0);
    assert(pin.features == 0 && pin.raw_vref_capabilities == 0);
    /* Illustrative amplifier capability fields (not current gain). */
    {
        struct hda_amp_metadata amp = hda_metadata_amp(0x80033f3fU);
        assert(amp.zero_db_offset == 63 && amp.level_count == 64 &&
            amp.step_quarter_db == 4 && amp.mute_capable);
        amp = hda_metadata_amp(0x00010f00U);
        assert(amp.zero_db_offset == 0 && amp.level_count == 16 &&
            amp.step_quarter_db == 2 && !amp.mute_capable);
        amp = hda_metadata_amp(0);
        assert(amp.zero_db_offset == 0 && amp.level_count == 1 &&
            amp.step_quarter_db == 1 && !amp.mute_capable);
        amp = hda_metadata_amp(0x007f7f40U);
        assert(amp.zero_db_offset == 64 && amp.level_count == 128 &&
            amp.step_quarter_db == 128 && !amp.mute_capable);
    }
    {
        struct hda_amp_metadata amp = hda_metadata_amp(0x80033f3fU);
        struct hda_amp_gain_bounds bounds = hda_metadata_amp_bounds(&amp);
        assert(bounds.known && bounds.min_quarter_db == -252 && bounds.max_quarter_db == 0);
        amp = hda_metadata_amp(0x00010f00U);
        bounds = hda_metadata_amp_bounds(&amp);
        assert(bounds.known && bounds.min_quarter_db == 0 && bounds.max_quarter_db == 30);
        amp = hda_metadata_amp(0x00030f07U);
        bounds = hda_metadata_amp_bounds(&amp);
        assert(bounds.known && bounds.min_quarter_db == -28 && bounds.max_quarter_db == 32);
        amp = hda_metadata_amp(0);
        bounds = hda_metadata_amp_bounds(&amp);
        assert(!bounds.known);
        amp = hda_metadata_amp(0x007f7f40U);
        bounds = hda_metadata_amp_bounds(&amp);
        assert(bounds.known && bounds.min_quarter_db == -8192 && bounds.max_quarter_db == 8064);
    }
    {
        struct hda_amp_metadata amp = hda_metadata_amp(0x80033f3fU);
        struct hda_amp_gain gain;
        uint32_t index;
        gain = hda_metadata_amp_gain_at(&amp, 0);
        assert(gain.known && gain.quarter_db == -252);
        gain = hda_metadata_amp_gain_at(&amp, 32);
        assert(gain.known && gain.quarter_db == -124);
        gain = hda_metadata_amp_gain_at(&amp, 63);
        assert(gain.known && gain.quarter_db == 0);
        assert(!hda_metadata_amp_gain_at(&amp, 64).known);
        amp = hda_metadata_amp(0x00030f07U);
        gain = hda_metadata_amp_gain_at(&amp, 7);
        assert(gain.known && gain.quarter_db == 0);
        gain = hda_metadata_amp_gain_at(&amp, 15);
        assert(gain.known && gain.quarter_db == 32);
        amp = hda_metadata_amp(0x007f7f40U);
        for (index = 0; index < 128; index++) {
            gain = hda_metadata_amp_gain_at(&amp, index);
            assert(gain.known && gain.quarter_db == ((int)index - 64) * 128);
        }
        assert(!hda_metadata_amp_gain_at(&amp, 128).known);
        amp = hda_metadata_amp(0);
        assert(!hda_metadata_amp_gain_at(&amp, 0).known);
        assert(!hda_metadata_amp_gain_at(NULL, 0).known);
    }
    {
        const struct hda_amp_observation group = {true, 0x80033f3fU};
        const struct hda_amp_observation widget = {true, 0x00010f00U};
        const struct hda_amp_observation absent = {false, 0};
        const struct hda_amp_observation zero = {true, 0};
        struct hda_widget_amp_metadata selected;
        const uint32_t input = HDA_WIDGET_INPUT_AMP;
        const uint32_t both = input | HDA_WIDGET_OUTPUT_AMP | (2U << 20);
        selected = hda_metadata_widget_amp(input, HDA_AMP_INPUT, group, widget);
        assert(selected.origin == HDA_AMP_ORIGIN_GROUP && selected.amp.level_count == 64);
        selected = hda_metadata_widget_amp(input, HDA_AMP_OUTPUT, group, widget);
        assert(selected.origin == HDA_AMP_ORIGIN_ABSENT);
        selected = hda_metadata_widget_amp(input | HDA_WIDGET_AMP_OVERRIDE,
            HDA_AMP_INPUT, group, widget);
        assert(selected.origin == HDA_AMP_ORIGIN_WIDGET && selected.amp.level_count == 16);
        selected = hda_metadata_widget_amp(both, HDA_AMP_OUTPUT, group, widget);
        assert(selected.origin == HDA_AMP_ORIGIN_GROUP && selected.amp.level_count == 64);
        selected = hda_metadata_widget_amp(both | HDA_WIDGET_AMP_OVERRIDE,
            HDA_AMP_OUTPUT, group, absent);
        assert(selected.origin == HDA_AMP_ORIGIN_UNKNOWN);
        selected = hda_metadata_widget_amp(both, HDA_AMP_INPUT, absent, widget);
        assert(selected.origin == HDA_AMP_ORIGIN_UNKNOWN);
        selected = hda_metadata_widget_amp(both, HDA_AMP_INPUT, zero, widget);
        assert(selected.origin == HDA_AMP_ORIGIN_GROUP && selected.amp.level_count == 1);
    }
    {
        /* Illustrative default configuration, not measured hardware. */
        struct hda_pin_configuration cfg = hda_metadata_pin_configuration(0x90170110U);
        assert(cfg.connectivity == HDA_PIN_CONNECTIVITY_FIXED &&
            cfg.location == 0x10 && cfg.default_device == 1 &&
            cfg.connection_type == 7 && cfg.color == 0 &&
            cfg.misc == 1 && cfg.association == 1 && cfg.sequence == 0);
        cfg = hda_metadata_pin_configuration(0x02214021U);
        assert(cfg.connectivity == HDA_PIN_CONNECTIVITY_JACK &&
            cfg.location == 2 && cfg.default_device == 2 &&
            cfg.connection_type == 1 && cfg.color == 4 &&
            cfg.misc == 0 && cfg.association == 2 && cfg.sequence == 1);
        cfg = hda_metadata_pin_configuration(0x40000000U);
        assert(cfg.connectivity == HDA_PIN_CONNECTIVITY_NONE);
        cfg = hda_metadata_pin_configuration(0xc0000000U);
        assert(cfg.connectivity == HDA_PIN_CONNECTIVITY_BOTH);
    }
    {
        const struct hda_format_observation first = {true, 0x000a0160, 3};
        const struct hda_format_observation second = {true, 0x00020440, 5};
        const struct hda_format_observation empty = {true, 0, 0};
        const struct hda_format_observation disjoint = {true, 0x00100400, 4};
        const struct hda_format_observation missing = {false, 0, 0};
        struct hda_common_format_metadata common =
            hda_metadata_common_format(first, second);
        assert(common.available && common.format.rate_count == 1 &&
            common.format.rates[0] == 48000 && common.format.width_count == 1 &&
            common.format.widths[0] == 16 &&
            common.format.stream_formats == HDA_STREAM_PCM);
        common = hda_metadata_common_format(second, first);
        assert(common.available && common.format.rates[0] == 48000 &&
            common.format.widths[0] == 16);
        common = hda_metadata_common_format(first, first);
        assert(common.available && common.format.rate_count == 3 &&
            common.format.width_count == 2 && common.format.stream_formats == 3);
        common = hda_metadata_common_format(first, disjoint);
        assert(common.available && common.format.rate_count == 0 &&
            common.format.width_count == 0 && common.format.stream_formats == 0);
        common = hda_metadata_common_format(first, empty);
        assert(common.available && common.format.rate_count == 0 &&
            common.format.width_count == 0 && common.format.stream_formats == 0);
        common = hda_metadata_common_format(missing, second);
        assert(!common.available && common.format.rate_count == 0);
        assert(!hda_metadata_common_format(first, missing).available);
    }
    puts("HDA codec, function group, widget, format, pin and amplifier metadata passed");
    return 0;
}
