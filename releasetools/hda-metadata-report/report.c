/* Offline developer tool: display supplied HDA advertisements only. */
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

#include "hda_metadata.h"

static bool
parse_word(const char *text, uint32_t *word)
{
    uint32_t value = 0;
    unsigned int digits = 0;

    if (text[0] == '0' && (text[1] == 'x' || text[1] == 'X'))
        text += 2;
    for (; *text; text++) {
        unsigned int digit;
        if (*text >= '0' && *text <= '9')
            digit = (unsigned int)(*text - '0');
        else if (*text >= 'a' && *text <= 'f')
            digit = (unsigned int)(*text - 'a') + 10U;
        else if (*text >= 'A' && *text <= 'F')
            digit = (unsigned int)(*text - 'A') + 10U;
        else
            return false;
        if (++digits > 8U)
            return false;
        value = (value << 4) | digit;
    }
    if (digits == 0)
        return false;
    *word = value;
    return true;
}

static bool
parse_observation(const char *pcm, const char *stream,
    struct hda_format_observation *out)
{
    struct hda_format_observation value = {0};

    if (strcmp(pcm, "-") == 0 && strcmp(stream, "-") == 0) {
        *out = value;
        return true;
    }
    if (!parse_word(pcm, &value.pcm_word) ||
        !parse_word(stream, &value.stream_word))
        return false;
    value.available = true;
    *out = value;
    return true;
}

static void
print_group(uint32_t word)
{
    const struct hda_group_metadata group = hda_metadata_group(word);
    const char *name = "unknown";

    if (group.kind == HDA_GROUP_AUDIO)
        name = "audio";
    else if (group.kind == HDA_GROUP_VENDOR_MODEM)
        name = "vendor/modem";
    printf("Function group: %s (raw type 0x%02x)\n", name,
        (unsigned int)group.raw_type);
}

static bool
print_codec(uint32_t vendor, uint32_t revision)
{
    struct hda_codec_metadata codec;

    if (!hda_metadata_codec(vendor, revision, &codec))
        return false;
    printf("Codec identity: 0x%04x:0x%04x\n",
        (unsigned int)codec.vendor_id, (unsigned int)codec.product_id);
    printf("Codec specification: %u.%u\n",
        (unsigned int)codec.spec_major, (unsigned int)codec.spec_minor);
    printf("Codec revision: %u; stepping: %u\n",
        (unsigned int)codec.revision, (unsigned int)codec.stepping);
    return true;
}

static void
print_widget(uint32_t word)
{
    const struct hda_widget_metadata widget = hda_metadata_widget(word);
    const char *name = "unknown";

    switch (widget.kind) {
    case HDA_WIDGET_OUTPUT: name = "output"; break;
    case HDA_WIDGET_INPUT: name = "input"; break;
    case HDA_WIDGET_MIXER: name = "mixer"; break;
    case HDA_WIDGET_SELECTOR: name = "selector"; break;
    case HDA_WIDGET_PIN: name = "pin"; break;
    case HDA_WIDGET_POWER: name = "power"; break;
    case HDA_WIDGET_VOLUME_KNOB: name = "volume-knob"; break;
    case HDA_WIDGET_BEEP: name = "beep"; break;
    case HDA_WIDGET_VENDOR: name = "vendor"; break;
    case HDA_WIDGET_UNKNOWN: break;
    }
    printf("Widget kind: %s (raw type 0x%02x)\n", name,
        (unsigned int)widget.raw_type);
    printf("Advertised channels: %u\n", (unsigned int)widget.advertised_channels);
    printf("Advertised delay code: %u\n", (unsigned int)widget.delay_code);
    printf("Advertised widget features: 0x%04x\n",
        (unsigned int)widget.features);
}

static void
print_pin(uint32_t word)
{
    const struct hda_pin_metadata pin = hda_metadata_pin(word);
    static const struct {
        uint32_t mask;
        const char *name;
    } features[] = {
        { HDA_PIN_IMPEDANCE, "impedance-sensing" },
        { HDA_PIN_TRIGGER_REQUIRED, "trigger-required" },
        { HDA_PIN_PRESENCE_DETECT, "presence-detection" },
        { HDA_PIN_HEADPHONE_DRIVE, "headphone-drive" },
        { HDA_PIN_OUTPUT, "output" },
        { HDA_PIN_INPUT, "input" },
        { HDA_PIN_BALANCED_IO, "balanced-I/O" },
        { HDA_PIN_HDMI, "HDMI" },
        { HDA_PIN_EAPD, "EAPD" },
        { HDA_PIN_DISPLAYPORT, "DisplayPort" },
        { HDA_PIN_HIGH_BIT_RATE, "high-bit-rate" }
    };
    unsigned int i;

    printf("Pin advertised capabilities:\n");
    for (i = 0; i < sizeof(features) / sizeof(features[0]); i++)
        printf("  %s: %s\n", features[i].name,
            (pin.features & features[i].mask) ? "yes" : "no");
    printf("  VRef raw bitmap: 0x%02x\n",
        (unsigned int)pin.raw_vref_capabilities);
}

static void
print_pin_configuration(uint32_t word)
{
    const struct hda_pin_configuration cfg = hda_metadata_pin_configuration(word);
    const char *names[] = { "jack", "none", "fixed", "both" };

    printf("Pin default connectivity: %s\n", names[cfg.connectivity]);
    printf("Pin default location: 0x%02x\n", (unsigned)cfg.location);
    printf("Pin default device: 0x%x\n", (unsigned)cfg.default_device);
    printf("Pin default connection type: 0x%x\n", (unsigned)cfg.connection_type);
    printf("Pin default color: 0x%x\n", (unsigned)cfg.color);
    printf("Pin default misc: 0x%x\n", (unsigned)cfg.misc);
    printf("Pin default association: %u; sequence: %u\n",
        (unsigned)cfg.association, (unsigned)cfg.sequence);
}

static void
print_format_metadata(const struct hda_format_metadata *format)
{
    unsigned int i;

    printf("Advertised sample rates (Hz):");
    if (format->rate_count == 0)
        printf(" none");
    for (i = 0; i < format->rate_count; i++)
        printf(" %lu", (unsigned long)format->rates[i]);
    printf("\nAdvertised sample widths (bits):");
    if (format->width_count == 0)
        printf(" none");
    for (i = 0; i < format->width_count; i++)
        printf(" %u", (unsigned int)format->widths[i]);
    printf("\nAdvertised stream formats:");
    if (format->stream_formats == 0)
        printf(" none");
    if (format->stream_formats & HDA_STREAM_PCM)
        printf(" PCM");
    if (format->stream_formats & HDA_STREAM_FLOAT32)
        printf(" Float32");
    if (format->stream_formats & HDA_STREAM_AC3)
        printf(" AC3");
    printf("\n");
}

static void
print_format(uint32_t pcm, uint32_t stream)
{
    const struct hda_format_metadata format = hda_metadata_format(pcm, stream);

    print_format_metadata(&format);
}

static void
print_common_format(struct hda_format_observation first,
    struct hda_format_observation second)
{
    const struct hda_common_format_metadata common =
        hda_metadata_common_format(first, second);

    if (!common.available) {
        puts("Common format advertisement: unknown");
        return;
    }
    puts("Common format advertisement: observed intersection");
    print_format_metadata(&common.format);
}

static void
print_converter(uint32_t cap, struct hda_format_observation group,
    struct hda_format_observation widget)
{
    const struct hda_converter_format_metadata value =
        hda_metadata_converter_format(cap, group, widget);

    switch (value.origin) {
    case HDA_FORMAT_ORIGIN_GROUP:
        puts("Converter format source: function-group");
        break;
    case HDA_FORMAT_ORIGIN_WIDGET:
        puts("Converter format source: widget");
        break;
    default:
        puts("Converter format source: unknown");
        return;
    }
    print_format_metadata(&value.format);
}

static void
print_amp(uint32_t word, bool query, uint32_t index)
{
    const struct hda_amp_metadata amp = hda_metadata_amp(word);
    const struct hda_amp_gain_bounds bounds = hda_metadata_amp_bounds(&amp);

    printf("Amplifier advertised levels: %u\n", (unsigned)amp.level_count);
    printf("Advertised step (quarter dB): %u\n", (unsigned)amp.step_quarter_db);
    printf("Advertised zero-dB offset: %u\n", (unsigned)amp.zero_db_offset);
    printf("Advertised mute capability: %s\n", amp.mute_capable ? "yes" : "no");
    if (bounds.known)
        printf("Nominal gain bounds (quarter dB): %d - %d\n",
            (int)bounds.min_quarter_db, (int)bounds.max_quarter_db);
    else if (amp.level_count == 1)
        puts("Nominal gain bounds: unavailable (fixed gain)");
    else
        puts("Nominal gain bounds: unavailable");
    if (query) {
        const struct hda_amp_gain gain = hda_metadata_amp_gain_at(&amp, index);
        printf("Queried advertised index 0x%lx: ", (unsigned long)index);
        if (gain.known)
            printf("%d quarter dB\n", (int)gain.quarter_db);
        else
            puts("unavailable");
    }
}

int
main(int argc, char **argv)
{
    uint32_t first, second;
    struct hda_format_observation group, widget;

    if (argc == 3 && strcmp(argv[1], "amp") == 0 &&
        parse_word(argv[2], &first))
        print_amp(first, false, 0);
    else if (argc == 4 && strcmp(argv[1], "amp") == 0 &&
        parse_word(argv[2], &first) && parse_word(argv[3], &second))
        print_amp(first, true, second);
    else if (argc == 3 && strcmp(argv[1], "pin") == 0 &&
        parse_word(argv[2], &first))
        print_pin(first);
    else if (argc == 3 && strcmp(argv[1], "pin-config") == 0 &&
        parse_word(argv[2], &first))
        print_pin_configuration(first);
    else if (argc == 4 && strcmp(argv[1], "format") == 0 &&
        parse_word(argv[2], &first) && parse_word(argv[3], &second))
        print_format(first, second);
    else if (argc == 6 && strcmp(argv[1], "common-format") == 0 &&
        parse_observation(argv[2], argv[3], &group) &&
        parse_observation(argv[4], argv[5], &widget))
        print_common_format(group, widget);
    else if (argc == 7 && strcmp(argv[1], "converter") == 0 &&
        parse_word(argv[2], &first) &&
        parse_observation(argv[3], argv[4], &group) &&
        parse_observation(argv[5], argv[6], &widget))
        print_converter(first, group, widget);
    else if (argc == 4 && strcmp(argv[1], "codec") == 0 &&
        parse_word(argv[2], &first) && parse_word(argv[3], &second)) {
        if (!print_codec(first, second)) {
            fprintf(stderr, "Codec identity unavailable.\n");
            return 1;
        }
    } else if (argc == 3 && strcmp(argv[1], "group") == 0 &&
        parse_word(argv[2], &first))
        print_group(first);
    else if (argc == 3 && strcmp(argv[1], "widget") == 0 &&
        parse_word(argv[2], &first))
        print_widget(first);
    else {
        fprintf(stderr, "usage: hda-metadata-report pin HEXWORD\n"
            "       hda-metadata-report pin-config HEXWORD\n"
            "       hda-metadata-report amp CAP_HEXWORD [INDEX_HEXWORD]\n"
            "       hda-metadata-report format PCM_HEXWORD STREAM_HEXWORD\n"
            "       hda-metadata-report converter CAP GROUP_PCM GROUP_STREAM WIDGET_PCM WIDGET_STREAM\n"
            "       hda-metadata-report common-format FIRST_PCM FIRST_STREAM SECOND_PCM SECOND_STREAM\n"
            "Use - - for an unavailable format observation.\n"
            "       hda-metadata-report codec VENDOR_HEXWORD REVISION_HEXWORD\n"
            "       hda-metadata-report group TYPE_HEXWORD\n"
            "       hda-metadata-report widget CAP_HEXWORD\n"
            "Words must contain 1-8 hexadecimal digits (optional 0x).\n");
        return 2;
    }
    puts("Offline supplied values only; not measured hardware state.");
    return ferror(stdout) ? 1 : 0;
}
