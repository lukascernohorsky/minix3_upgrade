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

/* Reference RF model labels, not measured radio/board capabilities. */
enum ral_rf_model {
    RAL_RF_UNKNOWN,
    RAL_RF_RT2820,
    RAL_RF_RT2850,
    RAL_RF_RT2720,
    RAL_RF_RT2750
};

enum ral_rf_band_hint {
    RAL_RF_BAND_UNSPECIFIED,
    RAL_RF_SINGLE_BAND_NOMINAL,
    RAL_RF_DUAL_BAND_NOMINAL
};

struct ral_rf_metadata {
    uint32_t raw_code;
    enum ral_rf_model model;
    enum ral_rf_band_hint band_hint;
    uint8_t nominal_tx, nominal_rx;
};

struct ral_rf_metadata ral_metadata_rf(uint32_t rf_code);

#endif
