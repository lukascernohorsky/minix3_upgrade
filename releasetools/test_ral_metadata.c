#include <assert.h>
#include <stdio.h>
#include "ral_metadata.h"

int
main(void)
{
    static const struct {
        uint16_t product;
        enum ral_product_model model;
    } ralink[] = {
        { 0x0601, RAL_PRODUCT_RT2860 }, { 0x0681, RAL_PRODUCT_RT2890 },
        { 0x0701, RAL_PRODUCT_RT2760 }, { 0x0781, RAL_PRODUCT_RT2790 }
    };
    static const uint16_t edimax[] = {
        0x7708, 0x7727, 0x7728, 0x7738, 0x7748, 0x7758, 0x7768
    };
    struct ral_product_metadata product;
    struct ral_mac_identity mac;
    unsigned int i;

    for (i = 0; i < sizeof(ralink) / sizeof(ralink[0]); i++) {
        product = ral_metadata_product(0x1814, ralink[i].product);
        assert(product.vendor_id == 0x1814 &&
            product.product_id == ralink[i].product);
        assert(product.model == ralink[i].model &&
            product.brand == RAL_BRAND_RALINK);
    }

    for (i = 0; i < sizeof(edimax) / sizeof(edimax[0]); i++) {
        product = ral_metadata_product(0x1432, edimax[i]);
        assert(product.vendor_id == 0x1432 && product.product_id == edimax[i]);
        assert(product.model == RAL_PRODUCT_RT2860 &&
            product.brand == RAL_BRAND_EDIMAX);
    }

    /* Ordinary later-family and other-vendor devices remain unclassified. */
    product = ral_metadata_product(0x1814, 0x3090);
    assert(product.vendor_id == 0x1814 && product.product_id == 0x3090);
    assert(product.model == RAL_PRODUCT_UNKNOWN &&
        product.brand == RAL_BRAND_UNKNOWN);
    product = ral_metadata_product(0x8086, 0x0781);
    assert(product.model == RAL_PRODUCT_UNKNOWN);

    /* A product label is independent of observed MAC version/revision. */
    product = ral_metadata_product(0x1814, 0x0781);
    mac = ral_metadata_mac_identity(0x28600100U);
    assert(product.model == RAL_PRODUCT_RT2790 && mac.version == 0x2860);
    assert(mac.revision == 0x0100);
    mac = ral_metadata_mac_identity(0x28720200U);
    assert(mac.version == 0x2872 && mac.revision == 0x0200);

    puts("Ralink RT2860-family product labels and MAC identity metadata passed");
    return 0;
}
