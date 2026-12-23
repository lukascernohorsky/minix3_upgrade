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

#endif
