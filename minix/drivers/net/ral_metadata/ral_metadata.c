/* Adapted product-label classification from NetBSD if_ral_pci.c (1.26)
 * and MAC identity field interpretation from rt2860.c (1.36).
 * Pinned NetBSD/src@654655e59c0a07a220db08a3e12954e2dd33b064.
 * Numeric PCI IDs are factual identifiers verified against pcidevs.
 */
/*-
 * Copyright (c) 2007-2010 Damien Bergamini <damien.bergamini@free.fr>
 * Copyright (c) 2012 Bernhard Schmidt <bschmidt@FreeBSD.org>
 *
 * Permission to use, copy, modify, and distribute this software for any
 * purpose with or without fee is hereby granted, provided that the above
 * copyright notice and this permission notice appear in all copies.
 *
 * THE SOFTWARE IS PROVIDED "AS IS" AND THE AUTHOR DISCLAIMS ALL WARRANTIES
 * WITH REGARD TO THIS SOFTWARE INCLUDING ALL IMPLIED WARRANTIES OF
 * MERCHANTABILITY AND FITNESS. IN NO EVENT SHALL THE AUTHOR BE LIABLE FOR
 * ANY SPECIAL, DIRECT, INDIRECT, OR CONSEQUENTIAL DAMAGES OR ANY DAMAGES
 * WHATSOEVER RESULTING FROM LOSS OF USE, DATA OR PROFITS, WHETHER IN AN
 * ACTION OF CONTRACT, NEGLIGENCE OR OTHER TORTIOUS ACTION, ARISING OUT OF
 * OR IN CONNECTION WITH THE USE OR PERFORMANCE OF THIS SOFTWARE.
 */

/*-
 * Copyright (c) 2005-2010 Damien Bergamini <damien.bergamini@free.fr>
 *
 * Permission to use, copy, modify, and distribute this software for any
 * purpose with or without fee is hereby granted, provided that the above
 * copyright notice and this permission notice appear in all copies.
 *
 * THE SOFTWARE IS PROVIDED "AS IS" AND THE AUTHOR DISCLAIMS ALL WARRANTIES
 * WITH REGARD TO THIS SOFTWARE INCLUDING ALL IMPLIED WARRANTIES OF
 * MERCHANTABILITY AND FITNESS. IN NO EVENT SHALL THE AUTHOR BE LIABLE FOR
 * ANY SPECIAL, DIRECT, INDIRECT, OR CONSEQUENTIAL DAMAGES OR ANY DAMAGES
 * WHATSOEVER RESULTING FROM LOSS OF USE, DATA OR PROFITS, WHETHER IN AN
 * ACTION OF CONTRACT, NEGLIGENCE OR OTHER TORTIOUS ACTION, ARISING OUT OF
 * OR IN CONNECTION WITH THE USE OR PERFORMANCE OF THIS SOFTWARE.
 */

/* Nominal RF labels and chain metadata also reference NetBSD
 * rt2860reg.h (rev 1.7), same pinned commit. */
/*-
 * Copyright (c) 2007
 *	Damien Bergamini <damien.bergamini@free.fr>
 *
 * Permission to use, copy, modify, and distribute this software for any
 * purpose with or without fee is hereby granted, provided that the above
 * copyright notice and this permission notice appear in all copies.
 *
 * THE SOFTWARE IS PROVIDED "AS IS" AND THE AUTHOR DISCLAIMS ALL WARRANTIES
 * WITH REGARD TO THIS SOFTWARE INCLUDING ALL IMPLIED WARRANTIES OF
 * MERCHANTABILITY AND FITNESS. IN NO EVENT SHALL THE AUTHOR BE LIABLE FOR
 * ANY SPECIAL, DIRECT, INDIRECT, OR CONSEQUENTIAL DAMAGES OR ANY DAMAGES
 * WHATSOEVER RESULTING FROM LOSS OF USE, DATA OR PROFITS, WHETHER IN AN
 * ACTION OF CONTRACT, NEGLIGENCE OR OTHER TORTIOUS ACTION, ARISING OUT OF
 * OR IN CONNECTION WITH THE USE OR PERFORMANCE OF THIS SOFTWARE.
 */

#include "ral_metadata.h"

struct ral_product_entry {
    uint16_t vendor, product;
    enum ral_product_model model;
    enum ral_product_brand brand;
};

/* Deliberately limited to first-generation RT2860-family product labels.
 * An observed label is neither a silicon identity nor a driver match. */
static const struct ral_product_entry products[] = {
    { 0x1814, 0x0601, RAL_PRODUCT_RT2860, RAL_BRAND_RALINK },
    { 0x1814, 0x0681, RAL_PRODUCT_RT2890, RAL_BRAND_RALINK },
    { 0x1814, 0x0701, RAL_PRODUCT_RT2760, RAL_BRAND_RALINK },
    { 0x1814, 0x0781, RAL_PRODUCT_RT2790, RAL_BRAND_RALINK },
    { 0x1432, 0x7708, RAL_PRODUCT_RT2860, RAL_BRAND_EDIMAX },
    { 0x1432, 0x7727, RAL_PRODUCT_RT2860, RAL_BRAND_EDIMAX },
    { 0x1432, 0x7728, RAL_PRODUCT_RT2860, RAL_BRAND_EDIMAX },
    { 0x1432, 0x7738, RAL_PRODUCT_RT2860, RAL_BRAND_EDIMAX },
    { 0x1432, 0x7748, RAL_PRODUCT_RT2860, RAL_BRAND_EDIMAX },
    { 0x1432, 0x7758, RAL_PRODUCT_RT2860, RAL_BRAND_EDIMAX },
    { 0x1432, 0x7768, RAL_PRODUCT_RT2860, RAL_BRAND_EDIMAX }
};

struct ral_product_metadata
ral_metadata_product(uint16_t vendor_id, uint16_t product_id)
{
    struct ral_product_metadata value = { vendor_id, product_id,
        RAL_PRODUCT_UNKNOWN, RAL_BRAND_UNKNOWN };
    unsigned int i;

    for (i = 0; i < sizeof(products) / sizeof(products[0]); i++) {
        if (products[i].vendor != vendor_id ||
            products[i].product != product_id)
            continue;
        value.model = products[i].model;
        value.brand = products[i].brand;
        break;
    }
    return value;
}

struct ral_mac_identity
ral_metadata_mac_identity(uint32_t version_word)
{
    /* Only the supplied word is interpreted. Its acquisition and validity
     * are the responsibility of a future qualified frontend. */
    struct ral_mac_identity value = {
        (uint16_t)(version_word >> 16),
        (uint16_t)version_word
    };

    return value;
}

struct ral_rf_metadata
ral_metadata_rf(uint32_t rf_code)
{
    /* Nominal reference-model information, not a board calibration or
     * operating mode. No acquisition, channel selection or radio control. */
    static const struct {
        uint32_t code;
        enum ral_rf_model model;
        enum ral_rf_band_hint band_hint;
        uint8_t nominal_tx, nominal_rx;
    } radios[] = {
        { 1, RAL_RF_RT2820, RAL_RF_SINGLE_BAND_NOMINAL, 2, 3 },
        { 2, RAL_RF_RT2850, RAL_RF_DUAL_BAND_NOMINAL, 2, 3 },
        { 3, RAL_RF_RT2720, RAL_RF_SINGLE_BAND_NOMINAL, 1, 2 },
        { 4, RAL_RF_RT2750, RAL_RF_DUAL_BAND_NOMINAL, 1, 2 }
    };
    struct ral_rf_metadata value = { rf_code, RAL_RF_UNKNOWN,
        RAL_RF_BAND_UNSPECIFIED, 0, 0 };
    unsigned int i;

    for (i = 0; i < sizeof(radios) / sizeof(radios[0]); ++i) {
        if (rf_code != radios[i].code)
            continue;
        value.model = radios[i].model;
        value.band_hint = radios[i].band_hint;
        value.nominal_tx = radios[i].nominal_tx;
        value.nominal_rx = radios[i].nominal_rx;
        break;
    }
    return value;
}
