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
    assert(elantech_legacy_decode(&identity, new_release, sizeof(new_release), &sample));
    assert(sample.contact == ELANTECH_LEGACY_NONE && sample.fingers == 0);
    assert(sample.x == 0 && sample.y == 0 && !sample.left && sample.right);
    assert(elantech_legacy_decode(&identity, new_scroll, sizeof(new_scroll), &sample));
    assert(sample.contact == ELANTECH_LEGACY_SCROLL_SAMPLE && sample.fingers == 2);
    assert(sample.scroll_sample == 0x35 && sample.x == 0 && sample.y == 0);
    assert(elantech_legacy_decode(&identity, new_other, sizeof(new_other), &sample));
    assert(sample.contact == ELANTECH_LEGACY_UNHANDLED && sample.fingers == 3);
    assert(!elantech_legacy_identify(magic, later_version, &identity));
    assert(identity.version == 0x020830U);
    puts("Elantech legacy identity and ordinary six-byte contact observations passed");
    return 0;
}
