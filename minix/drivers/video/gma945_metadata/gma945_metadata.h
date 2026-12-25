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

/* Rectangular subset of a supplied synthetic linear surface. The extent
 * from first_byte to end_byte excludes the final row's trailing padding
 * but includes the gaps between rows. pixel_bytes counts only pixels.
 * Values are arithmetic descriptions, never memory access instructions.
 */
struct gma945_linear_region {
    uint64_t row_bytes, pixel_bytes, first_byte, end_byte;
};
bool gma945_linear_region(const struct gma945_linear_geometry *geometry,
    uint32_t x, uint32_t y, uint32_t width, uint32_t height,
    struct gma945_linear_region *out);

enum gma945_pixel_format {
    GMA945_PIXEL_RGB565,
    GMA945_PIXEL_XRGB8888
};
/* Logical pixel word only; no byte-order or hardware-mode assertion. */
struct gma945_pixel_layout {
    uint8_t bits_per_pixel, red_shift, green_shift, blue_shift;
    uint8_t red_bits, green_bits, blue_bits;
    uint32_t red_mask, green_mask, blue_mask, unused_mask;
};
bool gma945_pixel_layout(enum gma945_pixel_format format,
    struct gma945_pixel_layout *out);

/* Convert ordinary 8-bit RGB components into a logical pixel word.
 * Nearest representable component; unused bits are zero. No memory writes. */
bool gma945_pack_rgb(enum gma945_pixel_format format, uint8_t red,
    uint8_t green, uint8_t blue, uint32_t *out);

/* Expand logical pixel components to nearest 8-bit RGB. Ignore unused bits;
 * no storage byte order, device or memory interpretation is implied. */
struct gma945_rgb {
    uint8_t red, green, blue;
};
bool gma945_unpack_rgb(enum gma945_pixel_format format, uint32_t pixel,
    struct gma945_rgb *out);

#endif
