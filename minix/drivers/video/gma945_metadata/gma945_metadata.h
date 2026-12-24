#ifndef MINIX_GMA945_METADATA_H
#define MINIX_GMA945_METADATA_H

#include <stdint.h>
#include <stdbool.h>

enum gma945_product {
    GMA945_UNKNOWN,
    GMA945_DESKTOP,
    GMA945_MOBILE,
    GMA945_MOBILE_EMBEDDED
};

enum gma945_reference_status {
    GMA945_UNCLASSIFIED,
    GMA945_PRODUCT_LABEL_ONLY,
    GMA945_I915_DISPLAY_REFERENCE
};

/* Static product observations, not a graphics driver attachment or ABI. */
struct gma945_metadata {
    uint16_t vendor_id, product_id;
    uint8_t base_class;
    enum gma945_product product;
    enum gma945_reference_status reference;
    uint8_t reference_generation;
};

struct gma945_metadata gma945_classify(uint16_t vendor_id,
    uint16_t product_id, uint8_t base_class);

/* Descriptive linear geometry only; no hardware mode qualification. */
struct gma945_linear_geometry {
    uint32_t width, height, stride_bytes;
    uint8_t bits_per_pixel;
    uint64_t row_bytes, visible_bytes, storage_bytes;
};
bool gma945_linear_geometry(uint32_t width, uint32_t height,
    uint8_t bits_per_pixel, uint32_t stride_bytes,
    struct gma945_linear_geometry *out);

#endif
