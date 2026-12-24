/* Offline developer tool: display fixed illustrative USB audio metadata. */
#include <stdio.h>
#include <string.h>
#include "usb2.h"

struct profile {
	const char *name;
	const uint8_t *general, *format;
	size_t format_size;
	const uint8_t *feature;
	size_t feature_size;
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

static const uint8_t stereo_feature[] = {10, 0x24, 6, 5, 2, 1, 3, 2, 2, 0};
static const uint8_t mono_feature[] = {9, 0x24, 6, 6, 3, 1, 1, 0, 0};
static const uint8_t float_feature[] = {8, 0x24, 6, 7, 4, 1, 2, 0};

static const struct profile profiles[] = {
	{"stereo", stereo_general, stereo_format, sizeof(stereo_format), stereo_feature, sizeof(stereo_feature)},
	{"mono", mono_general, mono_format, sizeof(mono_format), mono_feature, sizeof(mono_feature)},
	{"float", float_general, float_format, sizeof(float_format), float_feature, sizeof(float_feature)}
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

static int
print_nominal(const struct usb2_uac_type1_metadata *format, uint32_t hz,
    const char *kind)
{
	struct usb2_uac_nominal_geometry geometry;

	if (usb2_uac_nominal_geometry(format, hz, &geometry) != USB2_OK)
		return 1;
	printf("Nominal payload %s: %lu Hz, %lu bytes/frame, %llu bytes/s\n",
	    kind, (unsigned long)hz, (unsigned long)geometry.frame_bytes,
	    (unsigned long long)geometry.bytes_per_second);
	return 0;
}

static void
usage(FILE *stream)
{
	fprintf(stream, "Usage: usb2-audio-report [--nominal|--bounds|--controls] stereo|mono|float\n");
}

int
main(int argc, char **argv)
{
	const struct profile *selected = NULL;
	const char *name;
	int nominal = 0, bounds_only = 0, controls = 0;
	struct usb2_uac_as_general general;
	struct usb2_uac_type1_metadata format;
	size_t i;

	if (argc == 2 && !strcmp(argv[1], "--help")) {
		usage(stdout);
		return 0;
	}
	if (argc == 3 && !strcmp(argv[1], "--nominal")) {
		nominal = 1;
		name = argv[2];
	} else if (argc == 3 && !strcmp(argv[1], "--bounds")) {
		bounds_only = 1;
		name = argv[2];
	} else if (argc == 3 && !strcmp(argv[1], "--controls")) {
		controls = 1;
		name = argv[2];
	} else if (argc == 2) {
		name = argv[1];
	} else {
		usage(stderr);
		return 2;
	}
	for (i = 0; i < sizeof(profiles) / sizeof(profiles[0]); i++) {
		if (!strcmp(name, profiles[i].name)) {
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
	if (nominal) {
		if (format.discrete_count) {
			for (i = 0; i < format.discrete_count; i++)
				if (print_nominal(&format, format.discrete_hz[i],
				    "at advertised rate"))
					return 1;
		} else if (print_nominal(&format, format.min_hz,
		    "at continuous lower endpoint") ||
		    (format.max_hz != format.min_hz &&
		    print_nominal(&format, format.max_hz,
		    "at continuous upper endpoint"))) {
			return 1;
		}
	}
	if (bounds_only) {
		struct usb2_uac_payload_bounds bounds;

		if (usb2_uac_nominal_bounds(&format, &bounds) != USB2_OK)
			return 1;
		printf("Nominal payload bounds: %lu bytes/frame, %llu - %llu bytes/s\n",
		    (unsigned long)bounds.frame_bytes,
		    (unsigned long long)bounds.min_bytes_per_second,
		    (unsigned long long)bounds.max_bytes_per_second);
	}
	if (controls) {
		struct usb2_uac_feature_metadata feature;

		if (usb2_decode_uac_feature_metadata(selected->feature,
		    selected->feature_size, &feature) != USB2_OK)
			return 1;
		printf("Advertised Feature Unit ID: %u, source ID: %u\n",
		    (unsigned)feature.unit_id, (unsigned)feature.source_id);
		printf("Advertised master controls: mute=%s volume=%s\n",
		    feature.master_controls & USB2_UAC_FEATURE_MUTE ? "yes" : "no",
		    feature.master_controls & USB2_UAC_FEATURE_VOLUME ? "yes" : "no");
		printf("Advertised logical channel control entries: %u\n",
		    (unsigned)feature.channels);
		for (i = 0; i < feature.channels; i++)
			printf("Advertised channel %u controls: mute=%s volume=%s\n",
			    (unsigned)i + 1U,
			    feature.channel_controls[i] & USB2_UAC_FEATURE_MUTE ? "yes" : "no",
			    feature.channel_controls[i] & USB2_UAC_FEATURE_VOLUME ? "yes" : "no");
	}
	puts("Synthetic descriptor metadata only; not measured hardware state.");
	return 0;
}
