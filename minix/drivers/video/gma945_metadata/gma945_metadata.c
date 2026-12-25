/* Adapted static 945 product-ID and reference generation information from
 * NetBSD i915_pciids.h (1.4) and i915_pci.c (1.5).
 * Pinned NetBSD/src@654655e59c0a07a220db08a3e12954e2dd33b064.
 * CPU-only metadata; no PCI access, graphics registers, or activation.
 */
/*
 * Copyright 2013 Intel Corporation
 * All Rights Reserved.
 *
 * Permission is hereby granted, free of charge, to any person obtaining a
 * copy of this software and associated documentation files (the
 * "Software"), to deal in the Software without restriction, including
 * without limitation the rights to use, copy, modify, merge, publish,
 * distribute, sub license, and/or sell copies of the Software, and to
 * permit persons to whom the Software is furnished to do so, subject to
 * the following conditions:
 *
 * The above copyright notice and this permission notice (including the
 * next paragraph) shall be included in all copies or substantial portions
 * of the Software.
 *
 * THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
 * IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
 * FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT.  IN NO EVENT SHALL
 * THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
 * LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING
 * FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER
 * DEALINGS IN THE SOFTWARE.
 */

/*
 * Copyright © 2016 Intel Corporation
 *
 * Permission is hereby granted, free of charge, to any person obtaining a
 * copy of this software and associated documentation files (the "Software"),
 * to deal in the Software without restriction, including without limitation
 * the rights to use, copy, modify, merge, publish, distribute, sublicense,
 * and/or sell copies of the Software, and to permit persons to whom the
 * Software is furnished to do so, subject to the following conditions:
 *
 * The above copyright notice and this permission notice (including the next
 * paragraph) shall be included in all copies or substantial portions of the
 * Software.
 *
 * THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
 * IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
 * FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT.  IN NO EVENT SHALL
 * THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
 * LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING
 * FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS
 * IN THE SOFTWARE.
 *
 */

#include "gma945_metadata.h"

struct gma945_metadata
gma945_classify(uint16_t vendor_id, uint16_t product_id, uint8_t base_class)
{
    struct gma945_metadata value = {
        vendor_id, product_id, base_class, GMA945_UNKNOWN,
        GMA945_UNCLASSIFIED, 0
    };

    if (vendor_id != 0x8086)
        return value;

    switch (product_id) {
    case 0x2772:
        value.product = GMA945_DESKTOP;
        break;
    case 0x27a2:
        value.product = GMA945_MOBILE;
        break;
    case 0x27ae:
        value.product = GMA945_MOBILE_EMBEDDED;
        break;
    case 0x27a6:
        /* An integrated-graphics product label in pcidevs but absent
         * from the pinned i915 945 attachment table. */
        value.product = GMA945_MOBILE;
        value.reference = GMA945_PRODUCT_LABEL_ONLY;
        return value;
    default:
        return value;
    }

    /* The upstream 945 list matches display class, not merely an ID.
     * This observation does not match or attach a MINIX driver. */
    value.reference = GMA945_PRODUCT_LABEL_ONLY;
    if (base_class == 0x03) {
        value.reference = GMA945_I915_DISPLAY_REFERENCE;
        value.reference_generation = 3;
    }
    return value;
}

bool
gma945_linear_geometry(uint32_t width, uint32_t height,
    uint8_t bits_per_pixel, uint32_t stride_bytes,
    struct gma945_linear_geometry *out)
{
    struct gma945_linear_geometry value = {0};
    uint64_t row;

    if (!out || !width || !height ||
        (bits_per_pixel != 16 && bits_per_pixel != 32))
        return false;
    row = (uint64_t)width * (bits_per_pixel / 8U);
    if (row > stride_bytes)
        return false;
    value.width = width;
    value.height = height;
    value.stride_bytes = stride_bytes;
    value.bits_per_pixel = bits_per_pixel;
    value.row_bytes = row;
    value.visible_bytes = row * height;
    value.storage_bytes = (uint64_t)stride_bytes * height;
    *out = value;
    return true;
}

bool
gma945_linear_region(const struct gma945_linear_geometry *geometry,
    uint32_t x, uint32_t y, uint32_t width, uint32_t height,
    struct gma945_linear_region *out)
{
    struct gma945_linear_geometry surface;
    struct gma945_linear_region value;
    uint32_t bytes_per_pixel;

    if (!geometry || !out || !width || !height ||
        !gma945_linear_geometry(geometry->width, geometry->height,
        geometry->bits_per_pixel, geometry->stride_bytes, &surface))
        return false;
    if (x >= surface.width || y >= surface.height ||
        width > surface.width - x || height > surface.height - y)
        return false;

    bytes_per_pixel = surface.bits_per_pixel / 8U;
    value.row_bytes = (uint64_t)width * bytes_per_pixel;
    value.pixel_bytes = value.row_bytes * height;
    value.first_byte = (uint64_t)y * surface.stride_bytes +
        (uint64_t)x * bytes_per_pixel;
    /* The rectangle lies inside the complete surface. The exclusive
     * end is at most stride_bytes * surface.height, which fits uint64_t.
     * Ignore derived fields supplied by the caller and use the fresh
     * surface arithmetic to establish the bound.
     */
    value.end_byte = value.first_byte +
        (uint64_t)(height - 1U) * surface.stride_bytes + value.row_bytes;
    *out = value;
    return true;
}

bool
gma945_pixel_layout(enum gma945_pixel_format format,
    struct gma945_pixel_layout *out)
{
    struct gma945_pixel_layout value;
    if (!out)
        return false;
    switch (format) {
    case GMA945_PIXEL_RGB565:
        value = (struct gma945_pixel_layout){
            16, 11, 5, 0, 5, 6, 5, 0xf800, 0x07e0, 0x001f, 0
        };
        break;
    case GMA945_PIXEL_XRGB8888:
        value = (struct gma945_pixel_layout){
            32, 16, 8, 0, 8, 8, 8, 0x00ff0000, 0x0000ff00, 0x000000ff, 0xff000000
        };
        break;
    default:
        return false;
    }
    *out = value;
    return true;
}

/* Only the two supported logical layouts are used here. */
static uint32_t
scale_component(uint8_t component, uint8_t bits)
{
    uint32_t maximum = (1U << bits) - 1U;
    return ((uint32_t)component * maximum + 127U) / 255U;
}

bool
gma945_pack_rgb(enum gma945_pixel_format format, uint8_t red,
    uint8_t green, uint8_t blue, uint32_t *out)
{
    struct gma945_pixel_layout layout;
    if (!out || !gma945_pixel_layout(format, &layout))
        return false;
    *out = (scale_component(red, layout.red_bits) << layout.red_shift) |
        (scale_component(green, layout.green_bits) << layout.green_shift) |
        (scale_component(blue, layout.blue_bits) << layout.blue_shift);
    return true;
}

static uint8_t
expand_component(uint32_t component, uint8_t bits)
{
    uint32_t maximum = (1U << bits) - 1U;
    return (uint8_t)((component * 255U + maximum / 2U) / maximum);
}

bool
gma945_unpack_rgb(enum gma945_pixel_format format, uint32_t pixel,
    struct gma945_rgb *out)
{
    struct gma945_pixel_layout layout;
    struct gma945_rgb value;

    if (!out || !gma945_pixel_layout(format, &layout))
        return false;
    value.red = expand_component((pixel & layout.red_mask) >> layout.red_shift,
        layout.red_bits);
    value.green = expand_component((pixel & layout.green_mask) >> layout.green_shift,
        layout.green_bits);
    value.blue = expand_component((pixel & layout.blue_mask) >> layout.blue_shift,
        layout.blue_bits);
    *out = value;
    return true;
}
