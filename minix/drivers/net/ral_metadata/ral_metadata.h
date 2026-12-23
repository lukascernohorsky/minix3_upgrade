#ifndef MINIX_RAL_METADATA_H
#define MINIX_RAL_METADATA_H

#include <stdbool.h>
#include <stdint.h>

/* PCI product labels, not independently established ASIC or radio types. */
enum ral_product_model {
    RAL_PRODUCT_UNKNOWN,
    RAL_PRODUCT_RT2760,
    RAL_PRODUCT_RT2790,
    RAL_PRODUCT_RT2860,
    RAL_PRODUCT_RT2890
};

enum ral_product_brand {
    RAL_BRAND_UNKNOWN,
    RAL_BRAND_RALINK,
    RAL_BRAND_EDIMAX
};

struct ral_product_metadata {
    uint16_t vendor_id, product_id;
    enum ral_product_model model;
    enum ral_product_brand brand;
};

struct ral_mac_identity {
    uint16_t version, revision;
};

struct ral_product_metadata ral_metadata_product(uint16_t vendor_id,
    uint16_t product_id);
struct ral_mac_identity ral_metadata_mac_identity(uint32_t version_word);

#endif
