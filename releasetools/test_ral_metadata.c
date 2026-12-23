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
    struct ral_rf_metadata rf;
    static const struct {
        uint32_t code;
        enum ral_rf_model model;
        enum ral_rf_band_hint hint;
        uint8_t tx, rx;
    } radio[] = {
        { 1, RAL_RF_RT2820, RAL_RF_SINGLE_BAND_NOMINAL, 2, 3 },
        { 2, RAL_RF_RT2850, RAL_RF_DUAL_BAND_NOMINAL, 2, 3 },
        { 3, RAL_RF_RT2720, RAL_RF_SINGLE_BAND_NOMINAL, 1, 2 },
        { 4, RAL_RF_RT2750, RAL_RF_DUAL_BAND_NOMINAL, 1, 2 }
    };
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


    /* Independent reference RF labels; not inferred from product/MAC. */
    for (i = 0; i < sizeof(radio) / sizeof(radio[0]); ++i) {
        rf = ral_metadata_rf(radio[i].code);
        assert(rf.raw_code == radio[i].code && rf.model == radio[i].model);
        assert(rf.band_hint == radio[i].hint);
        assert(rf.nominal_tx == radio[i].tx && rf.nominal_rx == radio[i].rx);
    }
    /* A later generation is deliberately outside this staged inventory. */
    rf = ral_metadata_rf(5);
    assert(rf.raw_code == 5 && rf.model == RAL_RF_UNKNOWN);
    assert(rf.band_hint == RAL_RF_BAND_UNSPECIFIED);
    assert(rf.nominal_tx == 0 && rf.nominal_rx == 0);
    puts("Ralink RT2860-family product, MAC and nominal RF metadata passed");
    return 0;
}
