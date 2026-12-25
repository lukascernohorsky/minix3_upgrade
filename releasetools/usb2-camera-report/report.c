/* Developer-only illustration of UVC descriptor metadata. */
#include <stdio.h>
#include <string.h>
#include "usb2.h"

struct profile {
    const char *name;
    const uint8_t *format, *frame;
    size_t format_size, frame_size;
};

static const uint8_t yuy2[] = {27, 0x24, 4, 1, 1, 'Y','U','Y','2',
	    0,0,0x10,0,0x80,0,0,0xaa,0,0x38,0x9b,0x71,
	    16,1,0,0,0,0};
static const uint8_t nv12[] = {27, 0x24, 4, 2, 1, 'N','V','1','2',
	    0,0,0x10,0,0x80,0,0,0xaa,0,0x38,0x9b,0x71,
	    12,1,0,0,0,0};
static const uint8_t mjpeg[] = {11, 0x24, 6, 3, 1, 0, 1, 0, 0, 0, 0};
static const uint8_t vga_frame[] = {30,0x24,5,1,0,0x80,2,0xe0,1,
	    0,0,0xca,8,0,0,0xca,8,0,0x60,9,0,0x15,0x16,5,0,1,
	    0x15,0x16,5,0};
static const uint8_t nv12_frame[] = {30,0x24,5,1,0,0x80,2,0xe0,1,
	    0,0x80,0x97,6,0,0x80,0x97,6,0,8,7,0,0x15,0x16,5,0,1,
	    0x15,0x16,5,0};
static const uint8_t continuous[] = {38,0x24,7,1,0,0x40,1,0xf0,0,
	    0x40,0x42,0x0f,0,0x80,0x96,0x98,0,0,0x58,2,0,0x2a,0x2c,0x0a,0,0,
	    0x15,0x16,5,0,0x2a,0x2c,0x0a,0,0x15,0x16,5,0};

static const struct profile profiles[] = {
    {"yuy2", yuy2, vga_frame, sizeof(yuy2), sizeof(vga_frame)},
    {"nv12", nv12, nv12_frame, sizeof(nv12), sizeof(nv12_frame)},
    {"mjpeg", mjpeg, continuous, sizeof(mjpeg), sizeof(continuous)}
};

static void
usage(FILE *stream)
{
    fputs("Usage: usb2-camera-report yuy2|nv12|mjpeg [interval-100ns]\n", stream);
}

/* Decimal 100-ns interval for an offline profile query only. */
static int
parse_interval(const char *text, uint32_t *value)
{
    uint32_t n = 0;
    for (; *text; text++) {
        unsigned digit;
        if (*text < '0' || *text > '9')
            return 0;
        digit = (unsigned)(*text - '0');
        if (n > (UINT32_MAX - digit) / 10U)
            return 0;
        n = n * 10U + digit;
    }
    if (!n)
        return 0;
    *value = n;
    return 1;
}

int
main(int argc, char **argv)
{
    const struct profile *p = NULL;
    struct usb2_uvc_format_metadata format;
    struct usb2_uvc_frame_metadata frame;
    struct usb2_uvc_frame_timing timing;
    size_t i;
    uint32_t query = 0;
    int advertised = 0;

    if (argc == 2 && !strcmp(argv[1], "--help")) {
        usage(stdout);
        return 0;
    }
    if (argc == 2 || (argc == 3 && parse_interval(argv[2], &query))) {
        for (i = 0; i < sizeof(profiles)/sizeof(profiles[0]); i++) {
            if (!strcmp(argv[1], profiles[i].name)) {
                p = &profiles[i];
                break;
            }
        }
    }
    if (!p) {
        usage(stderr);
        return 2;
    }
    if (usb2_decode_uvc_format_metadata(p->format, p->format_size, &format) != USB2_OK ||
        usb2_decode_uvc_frame_metadata(p->frame, p->frame_size, format.kind, &frame) != USB2_OK ||
        usb2_decode_uvc_frame_timing(p->frame, p->frame_size, format.kind, &timing) != USB2_OK) {
        fputs("Unable to decode illustrative profile.\n", stderr);
        return 1;
    }
    if (query && usb2_uvc_interval_advertised(p->frame, p->frame_size,
        format.kind, query, &advertised) != USB2_OK)
        return 1;
    printf("Illustrative UVC profile: %s\n", p->name);
    printf("Advertised frame: %ux%u\n", (unsigned)frame.width, (unsigned)frame.height);
    printf("Advertised default interval (100 ns): %lu\n", (unsigned long)timing.default_interval);
    printf("Advertised interval bounds (100 ns): %lu - %lu\n",
        (unsigned long)timing.min_interval, (unsigned long)timing.max_interval);
    if (timing.discrete_count)
        printf("Advertised discrete intervals: %u\n", (unsigned)timing.discrete_count);
    else
        printf("Advertised continuous step (100 ns): %lu\n", (unsigned long)timing.step_interval);
    if (query)
        printf("Queried interval (100 ns): %lu; advertised: %s\n",
            (unsigned long)query, advertised ? "yes" : "no");
    puts("Synthetic descriptor metadata only; not measured hardware state.");
    return 0;
}
