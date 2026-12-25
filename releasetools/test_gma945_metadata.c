#include <assert.h>
#include <stdio.h>
#include "gma945_metadata.h"

int
main(void)
{
    static const struct {
        uint16_t product;
        enum gma945_product label;
    } known[] = {
        { 0x2772, GMA945_DESKTOP },
        { 0x27a2, GMA945_MOBILE },
        { 0x27ae, GMA945_MOBILE_EMBEDDED }
    };
    struct gma945_metadata graphics;
    struct gma945_linear_geometry geometry;
    struct gma945_linear_region region;
    struct gma945_pixel_layout layout;
    uint32_t pixel;
    struct gma945_rgb rgb;
    unsigned int i;

    for (i = 0; i < sizeof(known) / sizeof(known[0]); ++i) {
        graphics = gma945_classify(0x8086, known[i].product, 0x03);
        assert(graphics.vendor_id == 0x8086 &&
            graphics.product_id == known[i].product &&
            graphics.base_class == 0x03);
        assert(graphics.product == known[i].label);
        assert(graphics.reference == GMA945_I915_DISPLAY_REFERENCE &&
            graphics.reference_generation == 3);
    }

    /* A secondary product label, not a reference attachment entry. */
    graphics = gma945_classify(0x8086, 0x27a6, 0x03);
    assert(graphics.product == GMA945_MOBILE &&
        graphics.reference == GMA945_PRODUCT_LABEL_ONLY);
    assert(graphics.reference_generation == 0);

    /* A 945 host bridge and a different display family are not candidates. */
    graphics = gma945_classify(0x8086, 0x27a0, 0x06);
    assert(graphics.product == GMA945_UNKNOWN &&
        graphics.reference == GMA945_UNCLASSIFIED);
    graphics = gma945_classify(0x8086, 0x29a2, 0x03);
    assert(graphics.product == GMA945_UNKNOWN && graphics.reference_generation == 0);
    assert(gma945_linear_geometry(1024, 600, 32, 4096, &geometry));
    assert(geometry.row_bytes == 4096 && geometry.visible_bytes == 2457600 &&
        geometry.storage_bytes == 2457600);
    assert(gma945_linear_geometry(1024, 600, 16, 2048, &geometry));
    assert(geometry.visible_bytes == 1228800 && geometry.storage_bytes == 1228800);
    assert(gma945_linear_geometry(1366, 768, 32, 5504, &geometry));
    assert(geometry.row_bytes == 5464 && geometry.visible_bytes == 4196352 &&
        geometry.storage_bytes == 4227072);
    assert(!gma945_linear_geometry(1366, 768, 24, 5504, &geometry));
    assert(!gma945_linear_geometry(1366, 768, 32, 5460, &geometry));
    assert(geometry.width == 1366 && geometry.stride_bytes == 5504);
    assert(!gma945_linear_geometry(0, 600, 32, 4096, &geometry));
    assert(!gma945_linear_geometry(1024, 600, 32, 4096, NULL));
    /* Full and partial surfaces: total storage includes the last row's
     * padding whereas the region's exclusive end stops at its pixels.
     */
    assert(gma945_linear_region(&geometry, 0, 0, 1366, 768, &region));
    assert(region.row_bytes == 5464 && region.pixel_bytes == 4196352 &&
        region.first_byte == 0 && region.end_byte == 4227032);
    assert(gma945_linear_region(&geometry, 523, 264, 320, 240, &region));
    assert(region.row_bytes == 1280 && region.pixel_bytes == 307200 &&
        region.first_byte == 1455148 && region.end_byte == 2771884);
    assert(gma945_linear_region(&geometry, 1365, 767, 1, 1, &region));
    assert(region.row_bytes == 4 && region.pixel_bytes == 4 &&
        region.first_byte == 4227028 && region.end_byte == 4227032);
    assert(gma945_linear_geometry(1024, 600, 16, 2048, &geometry));
    assert(gma945_linear_region(&geometry, 352, 180, 320, 240, &region));
    assert(region.row_bytes == 640 && region.pixel_bytes == 153600 &&
        region.first_byte == 369344 && region.end_byte == 859456);
    assert(gma945_linear_region(&geometry, 0, 0, 1024, 600, &region));
    assert(region.first_byte == 0 && region.end_byte == 1228800 &&
        region.pixel_bytes == 1228800);
    /* One row has no gap; a narrow multirow region retains row stride. */
    assert(gma945_linear_region(&geometry, 17, 18, 19, 1, &region));
    assert(region.end_byte - region.first_byte == 38 &&
        region.pixel_bytes == 38);
    assert(gma945_linear_region(&geometry, 17, 18, 1, 3, &region));
    assert(region.end_byte - region.first_byte == 4098 &&
        region.pixel_bytes == 6);
    /* Large, still representable synthetic geometry exercises the same
     * 64-bit arithmetic on a 32-bit target. No allocation is attempted.
     */
    assert(gma945_linear_geometry(100000, 100000, 32, 400000, &geometry));
    assert(gma945_linear_region(&geometry, 99999, 99999, 1, 1, &region));
    assert(region.first_byte == UINT64_C(39999999996) &&
        region.end_byte == UINT64_C(40000000000));
    assert(!gma945_linear_region(&geometry, 0, 0, 0, 1, &region));
    assert(!gma945_linear_region(&geometry, 100000, 0, 1, 1, &region));
    assert(!gma945_linear_region(&geometry, 0, 99999, 1, 2, &region));
    assert(region.first_byte == UINT64_C(39999999996) &&
        region.end_byte == UINT64_C(40000000000));

    assert(gma945_pixel_layout(GMA945_PIXEL_RGB565, &layout));
    assert(layout.bits_per_pixel == 16 && layout.red_shift == 11 &&
        layout.green_shift == 5 && layout.blue_shift == 0 &&
        layout.red_bits == 5 && layout.green_bits == 6 && layout.blue_bits == 5);
    assert(layout.red_mask == 0xf800 && layout.green_mask == 0x07e0 &&
        layout.blue_mask == 0x001f && layout.unused_mask == 0);
    assert(gma945_linear_geometry(1024, 600, layout.bits_per_pixel, 2048, &geometry));
    assert(geometry.visible_bytes == 1228800);
    assert(gma945_pixel_layout(GMA945_PIXEL_XRGB8888, &layout));
    assert(layout.bits_per_pixel == 32 && layout.red_shift == 16 &&
        layout.green_shift == 8 && layout.blue_shift == 0 &&
        layout.red_bits == 8 && layout.green_bits == 8 && layout.blue_bits == 8);
    assert(layout.red_mask == 0x00ff0000 && layout.green_mask == 0x0000ff00 &&
        layout.blue_mask == 0x000000ff && layout.unused_mask == 0xff000000);
    assert(gma945_linear_geometry(1024, 600, layout.bits_per_pixel, 4096, &geometry));
    assert(geometry.visible_bytes == 2457600);
    assert(!gma945_pixel_layout((enum gma945_pixel_format)2, &layout));
    assert(layout.red_mask == 0x00ff0000);
    assert(gma945_pack_rgb(GMA945_PIXEL_RGB565, 255, 0, 0, &pixel) && pixel == 0xf800);
    assert(gma945_pack_rgb(GMA945_PIXEL_RGB565, 0, 255, 0, &pixel) && pixel == 0x07e0);
    assert(gma945_pack_rgb(GMA945_PIXEL_RGB565, 0, 0, 255, &pixel) && pixel == 0x001f);
    assert(gma945_pack_rgb(GMA945_PIXEL_RGB565, 0, 0, 0, &pixel) && pixel == 0);
    assert(gma945_pack_rgb(GMA945_PIXEL_RGB565, 255, 255, 255, &pixel) && pixel == 0xffff);
    assert(gma945_pack_rgb(GMA945_PIXEL_RGB565, 128, 128, 128, &pixel) && pixel == 0x8410);
    assert(gma945_pack_rgb(GMA945_PIXEL_XRGB8888, 0x12, 0x34, 0x56, &pixel) && pixel == 0x00123456);
    assert(gma945_pack_rgb(GMA945_PIXEL_XRGB8888, 255, 255, 255, &pixel) && pixel == 0x00ffffff);
    for (i = 0; i < 256; ++i) {
        uint32_t expected = i * 0x010101U;
        assert(gma945_pack_rgb(GMA945_PIXEL_XRGB8888, (uint8_t)i, (uint8_t)i, (uint8_t)i, &pixel));
        assert(pixel == expected);
    }
    pixel = 0x00ffffff;
    assert(!gma945_pack_rgb((enum gma945_pixel_format)2, 0, 0, 0, &pixel) && pixel == 0x00ffffff);
    assert(!gma945_pack_rgb(GMA945_PIXEL_RGB565, 0, 0, 0, NULL));
    assert(gma945_unpack_rgb(GMA945_PIXEL_RGB565, 0xf800, &rgb));
    assert(rgb.red == 255 && rgb.green == 0 && rgb.blue == 0);
    assert(gma945_unpack_rgb(GMA945_PIXEL_RGB565, 0x8410, &rgb));
    assert(rgb.red == 132 && rgb.green == 130 && rgb.blue == 132);
    assert(gma945_unpack_rgb(GMA945_PIXEL_XRGB8888, 0xff123456, &rgb));
    assert(rgb.red == 0x12 && rgb.green == 0x34 && rgb.blue == 0x56);
    /* Every logical RGB565 word survives expansion and quantization. */
    for (uint32_t word = 0; word <= 0xffffU; ++word) {
        assert(gma945_unpack_rgb(GMA945_PIXEL_RGB565, word, &rgb));
        assert(gma945_pack_rgb(GMA945_PIXEL_RGB565, rgb.red, rgb.green,
            rgb.blue, &pixel) && pixel == word);
    }
    for (i = 0; i < 256; ++i) {
        assert(gma945_unpack_rgb(GMA945_PIXEL_XRGB8888, i * 0x010101U, &rgb));
        assert(rgb.red == i && rgb.green == i && rgb.blue == i);
    }
    rgb = (struct gma945_rgb){ 1, 2, 3 };
    assert(!gma945_unpack_rgb((enum gma945_pixel_format)2, 0, &rgb));
    assert(rgb.red == 1 && rgb.green == 2 && rgb.blue == 3);
    assert(!gma945_unpack_rgb(GMA945_PIXEL_RGB565, 0, NULL));
    puts("Intel 945 graphics product and i915 reference metadata passed");
    return 0;
}
