/* Offline developer tool: display fixed illustrative USB audio metadata. */
#include <stdio.h>
#include <string.h>
#include "usb2.h"

struct profile {
	const char *name;
	const uint8_t *general, *format;
	size_t format_size;
};

static const uint8_t stereo_general[] = {7, 0x24, 1, 2, 1, 1, 0};
static const uint8_t stereo_format[] = {14, 0x24, 2, 1, 2, 2, 16, 2,
	0x44, 0xac, 0, 0x80, 0xbb, 0};
static const uint8_t mono_general[] = {7, 0x24, 1, 3, 1, 2, 0};
static const uint8_t mono_format[] = {11, 0x24, 2, 1, 1, 1, 8, 1,
	0x40, 0x1f, 0};
static const uint8_t float_general[] = {7, 0x24, 1, 4, 2, 3, 0};
static const uint8_t float_format[] = {14, 0x24, 2, 1, 2, 4, 32, 0,
	0x80, 0xbb, 0, 0, 0x77, 1};

static const struct profile profiles[] = {
	{"stereo", stereo_general, stereo_format, sizeof(stereo_format)},
	{"mono", mono_general, mono_format, sizeof(mono_format)},
	{"float", float_general, float_format, sizeof(float_format)}
};

static const char *
encoding_name(enum usb2_uac_encoding encoding)
{
	switch (encoding) {
	case USB2_UAC_ENCODING_PCM: return "PCM";
	case USB2_UAC_ENCODING_PCM8: return "PCM8";
	case USB2_UAC_ENCODING_IEEE_FLOAT: return "IEEE_FLOAT";
	}
	return "unknown";
}

static void
usage(FILE *stream)
{
	fprintf(stream, "Usage: usb2-audio-report stereo|mono|float\n");
}

int
main(int argc, char **argv)
{
	const struct profile *selected = NULL;
	struct usb2_uac_as_general general;
	struct usb2_uac_type1_metadata format;
	size_t i;

	if (argc == 2 && !strcmp(argv[1], "--help")) {
		usage(stdout);
		return 0;
	}
	if (argc != 2) {
		usage(stderr);
		return 2;
	}
	for (i = 0; i < sizeof(profiles) / sizeof(profiles[0]); i++) {
		if (!strcmp(argv[1], profiles[i].name)) {
			selected = &profiles[i];
			break;
		}
	}
	if (!selected) {
		usage(stderr);
		return 2;
	}

	if (usb2_decode_uac_as_general(selected->general,
	    USB2_UAC_AS_GENERAL_SIZE, &general) != USB2_OK ||
	    usb2_decode_uac_type1_metadata(selected->format,
	    selected->format_size, &format) != USB2_OK) {
		fprintf(stderr, "Unable to decode the illustrative profile.\n");
		return 1;
	}

	printf("Illustrative UAC 1.0 profile: %s\n", selected->name);
	printf("Advertised encoding: %s\n", encoding_name(general.encoding));
	printf("Advertised terminal ID: %u\n", (unsigned)general.terminal_link);
	printf("Advertised delay (frames): %u\n", (unsigned)general.delay_frames);
	printf("Advertised channels: %u\n", (unsigned)format.channels);
	printf("Advertised subframe bytes: %u\n", (unsigned)format.subframe_bytes);
	printf("Advertised sample resolution (bits): %u\n",
	    (unsigned)format.resolution_bits);
	if (format.discrete_count) {
		printf("Advertised discrete frequencies (Hz):");
		for (i = 0; i < format.discrete_count; i++)
			printf(" %lu", (unsigned long)format.discrete_hz[i]);
		puts("");
	} else {
		printf("Advertised continuous frequency range (Hz): %lu - %lu\n",
		    (unsigned long)format.min_hz, (unsigned long)format.max_hz);
	}
	puts("Synthetic descriptor metadata only; not measured hardware state.");
	return 0;
}
