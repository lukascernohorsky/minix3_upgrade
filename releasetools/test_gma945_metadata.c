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
    puts("Intel 945 graphics product and i915 reference metadata passed");
    return 0;
}
