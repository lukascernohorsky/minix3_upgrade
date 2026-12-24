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
print_format(uint32_t pcm, uint32_t stream)
{
    const struct hda_format_metadata format = hda_metadata_format(pcm, stream);
    unsigned int i;

    printf("Advertised sample rates (Hz):");
    if (format.rate_count == 0)
        printf(" none");
    for (i = 0; i < format.rate_count; i++)
        printf(" %lu", (unsigned long)format.rates[i]);
    printf("\nAdvertised sample widths (bits):");
    if (format.width_count == 0)
        printf(" none");
    for (i = 0; i < format.width_count; i++)
        printf(" %u", (unsigned int)format.widths[i]);
    printf("\nAdvertised stream formats:");
    if (format.stream_formats == 0)
        printf(" none");
    if (format.stream_formats & HDA_STREAM_PCM)
        printf(" PCM");
    if (format.stream_formats & HDA_STREAM_FLOAT32)
        printf(" Float32");
    if (format.stream_formats & HDA_STREAM_AC3)
        printf(" AC3");
    printf("\n");
}

int
main(int argc, char **argv)
{
    uint32_t first, second;

    if (argc == 3 && strcmp(argv[1], "pin") == 0 &&
        parse_word(argv[2], &first))
        print_pin(first);
    else if (argc == 4 && strcmp(argv[1], "format") == 0 &&
        parse_word(argv[2], &first) && parse_word(argv[3], &second))
        print_format(first, second);
    else {
        fprintf(stderr, "usage: hda-metadata-report pin HEXWORD\n"
            "       hda-metadata-report format PCM_HEXWORD STREAM_HEXWORD\n"
            "Words must contain 1-8 hexadecimal digits (optional 0x).\n");
        return 2;
    }
    puts("Offline supplied values only; not measured hardware state.");
    return ferror(stdout) ? 1 : 0;
}
