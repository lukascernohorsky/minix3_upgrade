#ifndef MINIX_ELANTECH_LEGACY_H
#define MINIX_ELANTECH_LEGACY_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

enum elantech_legacy_profile {
    ELANTECH_LEGACY_OLD = 1,
    ELANTECH_LEGACY_NEW = 2
};

struct elantech_legacy_identity {
    uint32_t version;
    enum elantech_legacy_profile profile;
};

enum elantech_legacy_contact {
    ELANTECH_LEGACY_NONE,
    ELANTECH_LEGACY_POSITION,
    ELANTECH_LEGACY_SCROLL_SAMPLE,
    ELANTECH_LEGACY_UNHANDLED
};

/* CPU-only observations, not inputdriver mouse events or multitouch slots. */
struct elantech_legacy_sample {
    enum elantech_legacy_contact contact;
    uint16_t x, y;
    uint8_t fingers, scroll_sample;
    bool left, right;
};

bool elantech_legacy_identify(const uint8_t magic[3],
    const uint8_t firmware[3], struct elantech_legacy_identity *identity);
bool elantech_legacy_decode(const struct elantech_legacy_identity *identity,
    const uint8_t *packet, size_t length, struct elantech_legacy_sample *sample);

/* Explicit raw 12-bit bounds, to be supplied from a qualified calibration.
 * Neither these bounds nor the normalized values are physical dimensions. */
struct elantech_legacy_bounds {
    uint16_t x_min, x_max, y_min, y_max;
};

/* Inclusive software scale 0..65535, independent of CPU word size. */
struct elantech_legacy_position {
    uint16_t x, y;
};

bool elantech_legacy_normalize_position(
    const struct elantech_legacy_sample *sample,
    const struct elantech_legacy_bounds *bounds,
    struct elantech_legacy_position *position);

/* Difference between two independently supplied calibrated observations.
 * Neither continuity of contact nor a movement event is inferred. */
struct elantech_legacy_displacement {
    int32_t dx, dy;
};
bool elantech_legacy_measure_displacement(
    const struct elantech_legacy_sample *first,
    const struct elantech_legacy_sample *second,
    const struct elantech_legacy_bounds *bounds,
    struct elantech_legacy_displacement *displacement);

/* Compare independent decoded button observations, not input events. */
enum elantech_legacy_button {
    ELANTECH_LEGACY_BUTTON_LEFT = 1U,
    ELANTECH_LEGACY_BUTTON_RIGHT = 2U
};
struct elantech_legacy_button_difference {
    uint8_t before, after, added, removed;
};
bool elantech_legacy_compare_buttons(
    const struct elantech_legacy_sample *first,
    const struct elantech_legacy_sample *second,
    struct elantech_legacy_button_difference *difference);

#endif
