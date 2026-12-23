#include <assert.h>
#include <stdio.h>
#include "hda_metadata.h"

int
main(void)
{
    struct hda_codec_metadata codec;
    struct hda_group_metadata group;
    struct hda_widget_metadata widget;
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
    puts("HDA codec, function group and widget diagnostic metadata passed");
    return 0;
}
