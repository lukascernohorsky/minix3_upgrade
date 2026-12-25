#include <assert.h>
#include <stdio.h>
#include "elantech_legacy.h"

int
main(void)
{
    const uint8_t magic[] = { 0x3c, 0x03, 0xc8 };
    const uint8_t old_version[] = { 0x02, 0x00, 0x30 };
    const uint8_t new_version[] = { 0x02, 0x08, 0x30 };
    const uint8_t later_version[] = { 0x03, 0x00, 0x40 };
    const uint8_t old_position[] = { 0x4d, 0x03, 0x24, 0x08, 0x04, 0x92 };
    const uint8_t new_position[] = { 0x45, 0x03, 0x24, 0x02, 0x04, 0x92 };
    const uint8_t new_release[] = { 0x06, 0, 0, 0x02, 0, 0 };
    const uint8_t new_scroll[] = { 0x84, 0, 0x35, 0x02, 0, 0 };
    const uint8_t new_other[] = { 0xc4, 0, 0, 0x02, 0, 0 };
    struct elantech_legacy_identity identity;
    struct elantech_legacy_sample sample;
    const struct elantech_legacy_bounds bounds = { 0x224, 0x424, 0x392, 0x592 };
    const struct elantech_legacy_bounds whole = { 0, 0xfff, 0, 0xfff };
    struct elantech_legacy_position position;
    struct elantech_legacy_sample logical;
    struct elantech_legacy_sample start, finish;
    struct elantech_legacy_displacement displacement;
    struct elantech_legacy_button_difference buttons;

    assert(elantech_legacy_identify(magic, old_version, &identity));
    assert(identity.version == 0x020030U && identity.profile == ELANTECH_LEGACY_OLD);
    assert(elantech_legacy_decode(&identity, old_position, sizeof(old_position), &sample));
    assert(sample.contact == ELANTECH_LEGACY_POSITION && sample.fingers == 1);
    assert(sample.x == 0x324 && sample.y == 0x492 && sample.left && !sample.right);

    assert(elantech_legacy_identify(magic, new_version, &identity));
    assert(identity.version == 0x020830U && identity.profile == ELANTECH_LEGACY_NEW);
    assert(elantech_legacy_decode(&identity, new_position, sizeof(new_position), &sample));
    assert(sample.contact == ELANTECH_LEGACY_POSITION && sample.fingers == 1);
    assert(sample.x == 0x324 && sample.y == 0x492 && sample.left && !sample.right);

    /* Both axes of the normal captured-style sample lie at the calibrated
     * midpoint. The scale preserves the raw axis orientation. */
    assert(elantech_legacy_normalize_position(&sample, &bounds, &position));
    assert(position.x == 32768 && position.y == 32768);
    logical = sample;
    logical.x = bounds.x_min;
    logical.y = bounds.y_max;
    assert(elantech_legacy_normalize_position(&logical, &bounds, &position));
    assert(position.x == 0 && position.y == UINT16_MAX);
    logical.x = bounds.x_max;
    logical.y = bounds.y_min;
    assert(elantech_legacy_normalize_position(&logical, &bounds, &position));
    assert(position.x == UINT16_MAX && position.y == 0);
    logical.x = logical.y = 0xfff;
    assert(elantech_legacy_normalize_position(&logical, &whole, &position));
    assert(position.x == UINT16_MAX && position.y == UINT16_MAX);
    /* Monotonic coordinates across the inclusive 12-bit range. */
    for (uint16_t raw = 0; raw <= 0xfff; raw++) {
        uint16_t previous = raw == 0 ? 0 : position.x;
        logical.x = logical.y = raw;
        assert(elantech_legacy_normalize_position(&logical, &whole, &position));
        assert(position.x == position.y && position.x >= previous);
    }
    assert(position.x == UINT16_MAX);

    start = finish = sample;
    assert(elantech_legacy_measure_displacement(&start, &finish, &bounds,
        &displacement));
    assert(displacement.dx == 0 && displacement.dy == 0);
    start.x = bounds.x_min;
    start.y = bounds.y_max;
    finish.x = bounds.x_max;
    finish.y = bounds.y_min;
    assert(elantech_legacy_measure_displacement(&start, &finish, &bounds,
        &displacement));
    assert(displacement.dx == 65535 && displacement.dy == -65535);
    assert(elantech_legacy_measure_displacement(&finish, &start, &bounds,
        &displacement));
    assert(displacement.dx == -65535 && displacement.dy == 65535);
    assert(elantech_legacy_measure_displacement(&start, &sample, &bounds,
        &displacement));
    assert(displacement.dx == 32768 && displacement.dy == -32767);

    assert(elantech_legacy_decode(&identity, new_release, sizeof(new_release), &sample));
    assert(sample.contact == ELANTECH_LEGACY_NONE && sample.fingers == 0);
    assert(sample.x == 0 && sample.y == 0 && !sample.left && sample.right);
    assert(!elantech_legacy_normalize_position(&sample, &bounds, &position));
    assert(!elantech_legacy_measure_displacement(&start, &sample, &bounds,
        &displacement));
    assert(displacement.dx == 32768 && displacement.dy == -32767);
    assert(elantech_legacy_decode(&identity, new_scroll, sizeof(new_scroll), &sample));
    assert(sample.contact == ELANTECH_LEGACY_SCROLL_SAMPLE && sample.fingers == 2);
    assert(sample.scroll_sample == 0x35 && sample.x == 0 && sample.y == 0);
    assert(!elantech_legacy_normalize_position(&sample, &bounds, &position));
    assert(!elantech_legacy_measure_displacement(&start, &sample, &bounds,
        &displacement));
    assert(displacement.dx == 32768 && displacement.dy == -32767);
    assert(elantech_legacy_decode(&identity, new_other, sizeof(new_other), &sample));
    assert(sample.contact == ELANTECH_LEGACY_UNHANDLED && sample.fingers == 3);
    for (uint8_t a = 0; a < 4; a++) {
        const uint8_t ap[] = { (uint8_t)(0x04U | a), 0, 0, 0x02, 0, 0 };
        assert(elantech_legacy_decode(&identity, ap, sizeof ap, &start));
        for (uint8_t b = 0; b < 4; b++) {
            const uint8_t bp[] = { (uint8_t)(0x04U | b), 0, 0, 0x02, 0, 0 };
            assert(elantech_legacy_decode(&identity, bp, sizeof bp, &finish));
            assert(elantech_legacy_compare_buttons(&start, &finish, &buttons));
            assert(buttons.before == a && buttons.after == b);
            assert(buttons.added == (b & ~a) && buttons.removed == (a & ~b));
        }
    }
    assert(!elantech_legacy_compare_buttons(NULL, &finish, &buttons));
    assert(buttons.before == 3 && buttons.after == 3);
    assert(!elantech_legacy_compare_buttons(&start, NULL, &buttons));
    assert(!elantech_legacy_compare_buttons(&start, &finish, NULL));
    assert(!elantech_legacy_identify(magic, later_version, &identity));
    assert(identity.version == 0x020830U);
    puts("Elantech legacy identity, observations, calibrated coordinates and differences passed");
    return 0;
}
