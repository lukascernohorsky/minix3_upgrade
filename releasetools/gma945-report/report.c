#include <stdio.h>
#include <string.h>
#include "gma945_metadata.h"

struct profile {
    const char *name;
    uint32_t width, height, stride;
    enum gma945_pixel_format format;
};
static const struct profile profiles[] = {
    {"eee-rgb565", 1024, 600, 2048, GMA945_PIXEL_RGB565},
    {"eee-xrgb8888", 1024, 600, 4096, GMA945_PIXEL_XRGB8888},
    {"wide-xrgb8888", 1366, 768, 5504, GMA945_PIXEL_XRGB8888}
};

int main(int argc, char **argv)
{
    const struct profile *p = NULL;
    struct gma945_pixel_layout layout;
    struct gma945_linear_geometry geo;
    struct gma945_linear_region region;
    struct gma945_metadata identity;
    size_t i;
    if (argc == 2 && !strcmp(argv[1], "--help")) {
        puts("Usage: gma945-report eee-rgb565|eee-xrgb8888|wide-xrgb8888");
        return 0;
    }
    if (argc == 2)
        for (i = 0; i < sizeof(profiles)/sizeof(profiles[0]); ++i)
            if (!strcmp(argv[1], profiles[i].name)) p = &profiles[i];
    if (!p) {
        fputs("Usage: gma945-report eee-rgb565|eee-xrgb8888|wide-xrgb8888\n", stderr);
        return 2;
    }
    identity = gma945_classify(0x8086, 0x27ae, 0x03);
    if (!gma945_pixel_layout(p->format, &layout) ||
        !gma945_linear_geometry(p->width, p->height, layout.bits_per_pixel,
        p->stride, &geo) ||
        !gma945_linear_region(&geo, (geo.width - 320U) / 2U,
        (geo.height - 240U) / 2U, 320, 240, &region)) return 1;
    printf("Profile: %s\nReference PCI: %04x:%04x (generation %u)\n",
        p->name, (unsigned)identity.vendor_id, (unsigned)identity.product_id,
        (unsigned)identity.reference_generation);
    printf("Geometry: %lux%lu, %u bpp, stride %lu\n",
        (unsigned long)geo.width, (unsigned long)geo.height,
        (unsigned)geo.bits_per_pixel, (unsigned long)geo.stride_bytes);
    printf("Masks: R=%08lx G=%08lx B=%08lx unused=%08lx\n",
        (unsigned long)layout.red_mask, (unsigned long)layout.green_mask,
        (unsigned long)layout.blue_mask, (unsigned long)layout.unused_mask);
    printf("Visible bytes: %llu\nStorage bytes: %llu\n",
        (unsigned long long)geo.visible_bytes, (unsigned long long)geo.storage_bytes);
    printf("Illustrative centered 320x240 region: %llu pixel bytes, %llu row bytes\n",
        (unsigned long long)region.pixel_bytes, (unsigned long long)region.row_bytes);
    printf("Region byte extent [start,end): [%llu,%llu)\n",
        (unsigned long long)region.first_byte, (unsigned long long)region.end_byte);
    puts("Synthetic display metadata only; not measured hardware or a supported mode.");
    return 0;
}
