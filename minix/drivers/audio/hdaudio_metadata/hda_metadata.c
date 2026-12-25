/* Adapted diagnostic field definitions from NetBSD hdaudioreg.h (rev 1.4),
 * hdaudio.c (rev 1.18.12.1), hdafg.c (rev 1.32.4.1).
 * Pinned NetBSD/src@654655e59c0a07a220db08a3e12954e2dd33b064.
 */

/*
 * Copyright (c) 2009 Precedence Technologies Ltd <support@precedence.co.uk>
 * Copyright (c) 2009-2011 Jared D. McNeill <jmcneill@invisible.ca>
 * All rights reserved.
 *
 * This code is derived from software contributed to The NetBSD Foundation
 * by Precedence Technologies Ltd
 *
 * Redistribution and use in source and binary forms, with or without
 * modification, are permitted provided that the following conditions
 * are met:
 * 1. Redistributions of source code must retain the above copyright
 *    notice, this list of conditions and the following disclaimer.
 * 2. The name of the author may not be used to endorse or promote products
 *    derived from this software without specific prior written permission.
 *
 * THIS SOFTWARE IS PROVIDED BY THE AUTHOR ``AS IS'' AND ANY EXPRESS OR
 * IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE IMPLIED WARRANTIES
 * OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE DISCLAIMED.
 * IN NO EVENT SHALL THE AUTHOR BE LIABLE FOR ANY DIRECT, INDIRECT,
 * INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING,
 * BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES;
 * LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED
 * AND ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY,
 * OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY
 * OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF
 * SUCH DAMAGE.
 */

/*
 * Widget parsing from FreeBSD hdac.c:
 *
 * Copyright (c) 2006 Stephane E. Potvin <sepotvin@videotron.ca>
 * Copyright (c) 2006 Ariff Abdullah <ariff@FreeBSD.org>
 * Copyright (c) 2008 Alexander Motin <mav@FreeBSD.org>
 * All rights reserved.
 *
 * Redistribution and use in source and binary forms, with or without
 * modification, are permitted provided that the following conditions
 * are met:
 * 1. Redistributions of source code must retain the above copyright
 *    notice, this list of conditions and the following disclaimer.
 * 2. Redistributions in binary form must reproduce the above copyright
 *    notice, this list of conditions and the following disclaimer in the
 *    documentation and/or other materials provided with the distribution.
 *
 * THIS SOFTWARE IS PROVIDED BY THE AUTHOR AND CONTRIBUTORS ``AS IS'' AND
 * ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE
 * IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE
 * ARE DISCLAIMED.  IN NO EVENT SHALL THE AUTHOR OR CONTRIBUTORS BE LIABLE
 * FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL
 * DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS
 * OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION)
 * HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT
 * LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY
 * OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF
 * SUCH DAMAGE.
 */

#include "hda_metadata.h"

bool
hda_metadata_codec(uint32_t vendor_word, uint32_t revision_word,
    struct hda_codec_metadata *metadata)
{
    struct hda_codec_metadata value;

    if (!metadata || vendor_word == 0 || vendor_word == UINT32_MAX)
        return false;
    value.vendor_id = (uint16_t)(vendor_word >> 16);
    value.product_id = (uint16_t)vendor_word;
    value.spec_major = (uint8_t)((revision_word >> 20) & 0x0fU);
    value.spec_minor = (uint8_t)((revision_word >> 16) & 0x0fU);
    value.revision = (uint8_t)(revision_word >> 8);
    value.stepping = (uint8_t)revision_word;
    *metadata = value;
    return true;
}

struct hda_group_metadata
hda_metadata_group(uint32_t type_word)
{
    struct hda_group_metadata value;

    value.raw_type = (uint8_t)type_word;
    switch (value.raw_type) {
    case 1:
        value.kind = HDA_GROUP_AUDIO;
        break;
    case 2:
        value.kind = HDA_GROUP_VENDOR_MODEM;
        break;
    default:
        value.kind = HDA_GROUP_UNKNOWN;
        break;
    }
    return value;
}

struct hda_widget_metadata
hda_metadata_widget(uint32_t capabilities_word)
{
    struct hda_widget_metadata value;
    static const enum hda_widget_kind types[] = {
        HDA_WIDGET_OUTPUT, HDA_WIDGET_INPUT, HDA_WIDGET_MIXER,
        HDA_WIDGET_SELECTOR, HDA_WIDGET_PIN, HDA_WIDGET_POWER,
        HDA_WIDGET_VOLUME_KNOB, HDA_WIDGET_BEEP
    };

    value.raw_type = (uint8_t)((capabilities_word >> 20) & 0x0fU);
    if (value.raw_type < sizeof(types) / sizeof(types[0]))
        value.kind = types[value.raw_type];
    else if (value.raw_type == 0x0fU)
        value.kind = HDA_WIDGET_VENDOR;
    else
        value.kind = HDA_WIDGET_UNKNOWN;

    /* Combined extended count and stereo bit encode channels minus one. */
    value.advertised_channels = (uint8_t)(
        (((capabilities_word >> 13) & 0x07U) << 1) +
        (capabilities_word & 1U) + 1U);
    value.delay_code = (uint8_t)((capabilities_word >> 16) & 0x0fU);
    value.features = (uint16_t)(capabilities_word & UINT32_C(0x1ffe));
    return value;
}

struct hda_format_metadata
hda_metadata_format(uint32_t pcm_word, uint32_t stream_word)
{
    /* Intel HDA Table 139 and NetBSD hdafg_rate_supported/hdafg_bits_supported.
     * Report bits as advertised: no mandatory rate is synthesized, and
     * no stream-format programming or runtime combinations are implied. */
    static const uint32_t rates[HDA_FORMAT_RATE_MAX] = {
        8000, 11025, 16000, 22050, 32000, 44100,
        48000, 88200, 96000, 176400, 192000, 384000
    };
    static const uint8_t widths[HDA_FORMAT_WIDTH_MAX] = {
        8, 16, 20, 24, 32
    };
    struct hda_format_metadata value = {0};
    unsigned int i;

    for (i = 0; i < HDA_FORMAT_RATE_MAX; i++) {
        if (pcm_word & (UINT32_C(1) << i))
            value.rates[value.rate_count++] = rates[i];
    }
    for (i = 0; i < HDA_FORMAT_WIDTH_MAX; i++) {
        if (pcm_word & (UINT32_C(1) << (16U + i)))
            value.widths[value.width_count++] = widths[i];
    }
    value.stream_formats = (uint8_t)(stream_word &
        (HDA_STREAM_PCM | HDA_STREAM_FLOAT32 | HDA_STREAM_AC3));
    return value;
}

struct hda_common_format_metadata
hda_metadata_common_format(struct hda_format_observation first,
    struct hda_format_observation second)
{
    struct hda_common_format_metadata result = {0};

    if (!first.available || !second.available)
        return result;
    result.format = hda_metadata_format(first.pcm_word & second.pcm_word,
        first.stream_word & second.stream_word);
    result.available = true;
    return result;
}

struct hda_pin_metadata
hda_metadata_pin(uint32_t pin_capabilities_word)
{
    struct hda_pin_metadata value = {0};

    /* The caller supplies an applicable Pin Capabilities observation.
     * This reports static advertised flags, not Pin Sense or Pin Control. */
    value.features = pin_capabilities_word &
        (HDA_PIN_IMPEDANCE | HDA_PIN_TRIGGER_REQUIRED |
        HDA_PIN_PRESENCE_DETECT | HDA_PIN_HEADPHONE_DRIVE |
        HDA_PIN_OUTPUT | HDA_PIN_INPUT | HDA_PIN_BALANCED_IO |
        HDA_PIN_HDMI | HDA_PIN_EAPD | HDA_PIN_DISPLAYPORT |
        HDA_PIN_HIGH_BIT_RATE);
    value.raw_vref_capabilities = (uint8_t)(pin_capabilities_word >> 8);
    return value;
}

struct hda_converter_format_metadata
hda_metadata_converter_format(uint32_t capabilities_word,
    struct hda_format_observation group, struct hda_format_observation widget)
{
    struct hda_converter_format_metadata value = {0};
    struct hda_widget_metadata converter = hda_metadata_widget(capabilities_word);
    struct hda_format_observation selected;
    bool override;

    if (converter.kind != HDA_WIDGET_OUTPUT && converter.kind != HDA_WIDGET_INPUT)
        return value;
    override = (converter.features & HDA_WIDGET_FORMAT_OVERRIDE) != 0;
    selected = override ? widget : group;
    if (!selected.available)
        return value;
    value.origin = override ? HDA_FORMAT_ORIGIN_WIDGET : HDA_FORMAT_ORIGIN_GROUP;
    value.format = hda_metadata_format(selected.pcm_word, selected.stream_word);
    return value;
}


struct hda_amp_metadata
hda_metadata_amp(uint32_t capabilities_word)
{
    struct hda_amp_metadata result = {0};

    result.zero_db_offset = (uint8_t)(capabilities_word & 0x7fU);
    result.level_count = (uint8_t)(((capabilities_word >> 8) & 0x7fU) + 1U);
    result.step_quarter_db = (uint8_t)(((capabilities_word >> 16) & 0x7fU) + 1U);
    result.mute_capable = (capabilities_word & UINT32_C(0x80000000)) != 0;
    return result;
}


struct hda_amp_gain_bounds
hda_metadata_amp_bounds(const struct hda_amp_metadata *amp)
{
    struct hda_amp_gain_bounds result = {0};

    if (!amp || amp->level_count < 2 || amp->level_count > 128 ||
        !amp->step_quarter_db || amp->step_quarter_db > 128 ||
        amp->zero_db_offset >= amp->level_count)
        return result;
    result.min_quarter_db = (int16_t)(-(int32_t)amp->zero_db_offset *
        amp->step_quarter_db);
    result.max_quarter_db = (int16_t)(((int32_t)amp->level_count - 1 -
        amp->zero_db_offset) * amp->step_quarter_db);
    result.known = true;
    return result;
}


struct hda_amp_gain
hda_metadata_amp_gain_at(const struct hda_amp_metadata *amp, uint32_t index)
{
    struct hda_amp_gain result = {0};
    const struct hda_amp_gain_bounds bounds = hda_metadata_amp_bounds(amp);

    if (!bounds.known || index >= amp->level_count)
        return result;
    result.quarter_db = (int16_t)(((int32_t)index - amp->zero_db_offset) *
        amp->step_quarter_db);
    result.known = true;
    return result;
}


struct hda_widget_amp_metadata
hda_metadata_widget_amp(uint32_t capabilities_word,
    enum hda_amp_direction direction, struct hda_amp_observation group,
    struct hda_amp_observation widget)
{
    struct hda_widget_amp_metadata result = {0};
    struct hda_amp_observation selected;
    uint32_t presence;
    bool override;

    switch (direction) {
    case HDA_AMP_INPUT:
        presence = HDA_WIDGET_INPUT_AMP;
        break;
    case HDA_AMP_OUTPUT:
        presence = HDA_WIDGET_OUTPUT_AMP;
        break;
    default:
        return result;
    }
    if (!(capabilities_word & presence)) {
        result.origin = HDA_AMP_ORIGIN_ABSENT;
        return result;
    }
    override = (capabilities_word & HDA_WIDGET_AMP_OVERRIDE) != 0;
    selected = override ? widget : group;
    if (!selected.available)
        return result;
    result.origin = override ? HDA_AMP_ORIGIN_WIDGET : HDA_AMP_ORIGIN_GROUP;
    result.amp = hda_metadata_amp(selected.word);
    return result;
}


struct hda_pin_configuration
hda_metadata_pin_configuration(uint32_t word)
{
    struct hda_pin_configuration result = {0};

    result.sequence = (uint8_t)(word & 0xfU);
    result.association = (uint8_t)((word >> 4) & 0xfU);
    result.misc = (uint8_t)((word >> 8) & 0xfU);
    result.color = (uint8_t)((word >> 12) & 0xfU);
    result.connection_type = (uint8_t)((word >> 16) & 0xfU);
    result.default_device = (uint8_t)((word >> 20) & 0xfU);
    result.location = (uint8_t)((word >> 24) & 0x3fU);
    result.connectivity = (enum hda_pin_connectivity)((word >> 30) & 3U);
    return result;
}
