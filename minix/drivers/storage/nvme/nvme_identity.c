/* Controller identity field layout reference:
 * NetBSD nvmereg.h (rev 1.19), pinned NetBSD/src
 * 654655e59c0a07a220db08a3e12954e2dd33b064.
 * CPU-only diagnostic interpretation; no command or transport code.
 */
/*
 * Copyright (c) 2014 David Gwynne <dlg@openbsd.org>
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

#include "nvme_identity.h"
#include "nvme_wire.h"

/* Convert a fixed-width printable, space-padded identity field to a local
 * string. Also accept trailing zero padding from provided snapshots. */
static bool
identity_text(const uint8_t *src, size_t width, char *dest)
{
    size_t i;

    while (width != 0 && (src[width - 1] == ' ' || src[width - 1] == 0))
        --width;
    for (i = 0; i < width; ++i) {
        if (src[i] < 0x20U || src[i] > 0x7eU)
            return false;
        dest[i] = (char)src[i];
    }
    dest[width] = '\0';
    return true;
}

bool
nvme_identity_controller(const uint8_t *page, size_t length,
    struct nvme_controller_identity *identity)
{
    struct nvme_controller_identity value = {0};

    if (!page || !identity || length != MINIX_NVME_ID_SIZE)
        return false;

    /* Use the existing little-endian wire reader only at fixed widths. */
    value.vendor_id = (uint16_t)nvme_wire_get(page, 2);
    value.subsystem_vendor_id = (uint16_t)nvme_wire_get(page + 2, 2);
    value.controller_id = (uint16_t)nvme_wire_get(page + 78, 2);
    value.version = (uint32_t)nvme_wire_get(page + 80, 4);
    if (!identity_text(page + 4, NVME_IDENTITY_SERIAL_LEN, value.serial) ||
        !identity_text(page + 24, NVME_IDENTITY_MODEL_LEN, value.model) ||
        !identity_text(page + 64, NVME_IDENTITY_FIRMWARE_LEN, value.firmware))
        return false;

    *identity = value;
    return true;
}
