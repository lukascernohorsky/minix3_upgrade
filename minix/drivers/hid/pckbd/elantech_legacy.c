/* Adapted from NetBSD elantech.c (rev 1.6) and elantechvar.h (rev 1.2). */

/*-
 * Copyright (c) 2008 Jared D. McNeill <jmcneill@invisible.ca>
 * All rights reserved.
 *
 * Redistribution and use in source and binary forms, with or without
 * modification, are permitted provided that the following conditions
 * are met:
 * 1. Redistributions of source code must retain the above copyright
 *    notice, this list of conditions and the following disclaimer.
 * 2. Redistributions in binary form must reproduce the above copyright
 *    notice, this list of conditions and the following disclaimer in the
 *    documentation and/or other materials provided with the distribution.
 *
 * THIS SOFTWARE IS PROVIDED BY THE NETBSD FOUNDATION, INC. AND CONTRIBUTORS
 * ``AS IS'' AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED
 * TO, THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR
 * PURPOSE ARE DISCLAIMED.  IN NO EVENT SHALL THE FOUNDATION OR CONTRIBUTORS
 * BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR
 * CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF
 * SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS
 * INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN
 * CONTRACT, STRICT LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE)
 * ARISING IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF THE
 * POSSIBILITY OF SUCH DAMAGE.
 */

#include "elantech_legacy.h"

static enum elantech_legacy_profile
legacy_profile(uint32_t version)
{
    /* Limit this staged decoder to the 2.x firmware family and the
     * historical minimum 2.0x30. Later protocols need separate evidence. */
    if ((version >> 16) != 2 || (version & 0xffU) < 0x30U)
        return 0;
    return version >= 0x020800U ? ELANTECH_LEGACY_NEW : ELANTECH_LEGACY_OLD;
}

bool
elantech_legacy_identify(const uint8_t magic[3], const uint8_t firmware[3],
    struct elantech_legacy_identity *identity)
{
    struct elantech_legacy_identity value;

    if (!magic || !firmware || !identity)
        return false;
    if (magic[0] != 0x3c || magic[1] != 0x03 || magic[2] != 0xc8)
        return false;
    value.version = ((uint32_t)firmware[0] << 16) |
        ((uint32_t)firmware[1] << 8) | firmware[2];
    value.profile = legacy_profile(value.version);
    if (!value.profile)
        return false;
    *identity = value;
    return true;
}

bool
elantech_legacy_decode(const struct elantech_legacy_identity *identity,
    const uint8_t *packet, size_t length, struct elantech_legacy_sample *sample)
{
    struct elantech_legacy_sample value = { ELANTECH_LEGACY_NONE,
        0, 0, 0, 0, false, false };
    enum elantech_legacy_profile profile;

    if (!identity || !packet || !sample || length != 6)
        return false;
    profile = legacy_profile(identity->version);
    if (!profile || profile != identity->profile)
        return false;
    if (profile == ELANTECH_LEGACY_NEW) {
        if ((packet[0] & 0x0c) != 0x04 || (packet[3] & 0x0f) != 0x02)
            return false;
    } else {
        if ((packet[0] & 0x0c) != 0x0c || (packet[3] & 0x0e) != 0x08)
            return false;
    }

    value.fingers = packet[0] >> 6;
    value.left = (packet[0] & 1) != 0;
    value.right = (packet[0] & 2) != 0;
    switch (value.fingers) {
    case 0:
        /* Button observations remain useful; no position without a finger. */
        break;
    case 1:
        value.contact = ELANTECH_LEGACY_POSITION;
        value.x = (uint16_t)(((uint16_t)(packet[1] & 0x0f) << 8) |
            packet[2]);
        value.y = (uint16_t)(((uint16_t)(packet[4] & 0x0f) << 8) |
            packet[5]);
        break;
    case 2:
        value.contact = ELANTECH_LEGACY_SCROLL_SAMPLE;
        value.scroll_sample = packet[2];
        break;
    default:
        value.contact = ELANTECH_LEGACY_UNHANDLED;
        break;
    }
    *sample = value;
    return true;
}

/*
 * The legacy decoder above follows the reference packet layout. Calibration
 * is a separate MINIX software policy, not a NetBSD-derived physical range.
 */
static bool
normalize_axis(uint16_t raw, uint16_t low, uint16_t high, uint16_t *value)
{
    uint32_t span, offset;

    if (low >= high || high > 0x0fffU || raw < low || raw > high)
        return false;
    span = (uint32_t)high - low;
    offset = (uint32_t)raw - low;
    /* Round to nearest; the complete 12-bit range fits in uint32_t. */
    *value = (uint16_t)((offset * UINT32_C(65535) + span / 2) / span);
    return true;
}

bool
elantech_legacy_normalize_position(const struct elantech_legacy_sample *sample,
    const struct elantech_legacy_bounds *bounds,
    struct elantech_legacy_position *position)
{
    struct elantech_legacy_position value;

    if (!sample || !bounds || !position ||
        sample->contact != ELANTECH_LEGACY_POSITION || sample->fingers != 1)
        return false;
    if (!normalize_axis(sample->x, bounds->x_min, bounds->x_max, &value.x) ||
        !normalize_axis(sample->y, bounds->y_min, bounds->y_max, &value.y))
        return false;
    *position = value;
    return true;
}

bool
elantech_legacy_measure_displacement(
    const struct elantech_legacy_sample *first,
    const struct elantech_legacy_sample *second,
    const struct elantech_legacy_bounds *bounds,
    struct elantech_legacy_displacement *displacement)
{
    struct elantech_legacy_position from, to;
    struct elantech_legacy_displacement value;

    if (!displacement ||
        !elantech_legacy_normalize_position(first, bounds, &from) ||
        !elantech_legacy_normalize_position(second, bounds, &to))
        return false;
    value.dx = (int32_t)to.x - (int32_t)from.x;
    value.dy = (int32_t)to.y - (int32_t)from.y;
    *displacement = value;
    return true;
}

bool
elantech_legacy_compare_buttons(
    const struct elantech_legacy_sample *first,
    const struct elantech_legacy_sample *second,
    struct elantech_legacy_button_difference *difference)
{
    struct elantech_legacy_button_difference value;

    if (!first || !second || !difference)
        return false;
    value.before = (first->left ? ELANTECH_LEGACY_BUTTON_LEFT : 0U) |
        (first->right ? ELANTECH_LEGACY_BUTTON_RIGHT : 0U);
    value.after = (second->left ? ELANTECH_LEGACY_BUTTON_LEFT : 0U) |
        (second->right ? ELANTECH_LEGACY_BUTTON_RIGHT : 0U);
    value.added = value.after & (uint8_t)~value.before;
    value.removed = value.before & (uint8_t)~value.after;
    *difference = value;
    return true;
}
