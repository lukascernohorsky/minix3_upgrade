/* Offline examples of ordinary, independently supplied Elantech observations. */
#include <stdio.h>
#include <string.h>
#include "elantech_legacy.h"

struct profile {
    const char *name;
    uint8_t firmware[3], first[6], second[6];
};
static const struct profile profiles[] = {
    {"old", {0x02, 0x00, 0x30}, {0x4d, 0x03, 0x24, 0x08, 0x04, 0x92},
        {0x4c, 0x04, 0x24, 0x08, 0x03, 0x92}},
    {"new", {0x02, 0x08, 0x30}, {0x45, 0x03, 0x24, 0x02, 0x04, 0x92},
        {0x44, 0x04, 0x24, 0x02, 0x03, 0x92}},
    {"scroll", {0x02, 0x08, 0x30}, {0x45, 0x03, 0x24, 0x02, 0x04, 0x92},
        {0x84, 0, 0x35, 0x02, 0, 0}}
};
static const uint8_t magic[] = {0x3c, 0x03, 0xc8};
static const struct elantech_legacy_bounds bounds = {0x224, 0x424, 0x392, 0x592};

static const char *
contact_name(enum elantech_legacy_contact contact)
{
    switch (contact) {
    case ELANTECH_LEGACY_NONE: return "none";
    case ELANTECH_LEGACY_POSITION: return "position";
    case ELANTECH_LEGACY_SCROLL_SAMPLE: return "scroll-sample";
    case ELANTECH_LEGACY_UNHANDLED: return "unhandled";
    }
    return "unknown";
}

static void
show_sample(const char *label, const struct elantech_legacy_sample *s)
{
    struct elantech_legacy_position pos;
    printf("%s: %s, fingers=%u, left=%s, right=%s\n", label,
        contact_name(s->contact), (unsigned)s->fingers,
        s->left ? "pressed" : "released", s->right ? "pressed" : "released");
    if (s->contact == ELANTECH_LEGACY_POSITION)
        printf("%s raw position: %u,%u\n", label, (unsigned)s->x, (unsigned)s->y);
    else
        printf("%s raw position: unavailable\n", label);
    if (elantech_legacy_normalize_position(s, &bounds, &pos))
        printf("%s calibrated position: %u,%u\n", label, (unsigned)pos.x, (unsigned)pos.y);
    else
        printf("%s calibrated position: unavailable\n", label);
    if (s->contact == ELANTECH_LEGACY_SCROLL_SAMPLE)
        printf("%s raw scroll sample: %u\n", label, (unsigned)s->scroll_sample);
}

static void
usage(FILE *stream)
{
    fputs("Usage: elantech-report old|new|scroll\n", stream);
}

int
main(int argc, char **argv)
{
    const struct profile *p = NULL;
    struct elantech_legacy_identity id;
    struct elantech_legacy_sample first, second;
    struct elantech_legacy_displacement d;
    struct elantech_legacy_button_difference buttons;
    size_t i;
    if (argc == 2 && !strcmp(argv[1], "--help")) {
        usage(stdout);
        return ferror(stdout) ? 1 : 0;
    }
    if (argc == 2)
        for (i = 0; i < sizeof(profiles)/sizeof(profiles[0]); i++)
            if (!strcmp(argv[1], profiles[i].name)) {
                p = &profiles[i];
                break;
            }
    if (p == NULL) {
        usage(stderr);
        return 2;
    }
    if (!elantech_legacy_identify(magic, p->firmware, &id) ||
        !elantech_legacy_decode(&id, p->first, sizeof(p->first), &first) ||
        !elantech_legacy_decode(&id, p->second, sizeof(p->second), &second)) {
        fputs("Built-in example could not be decoded\n", stderr);
        return 1;
    }
    printf("Illustrative Elantech profile: %s\nFirmware: 0x%06lx (%s)\n",
        p->name, (unsigned long)id.version,
        id.profile == ELANTECH_LEGACY_OLD ? "old" : "new");
    puts("Calibration: x=548..1060, y=914..1426; software scale 0..65535");
    show_sample("First", &first);
    show_sample("Second", &second);
    if (elantech_legacy_measure_displacement(&first, &second, &bounds, &d))
        printf("Calibrated pair difference: %ld,%ld\n", (long)d.dx, (long)d.dy);
    else
        puts("Calibrated pair difference: unavailable");
    if (!elantech_legacy_compare_buttons(&first, &second, &buttons))
        return 1;
    printf("Button observation difference: added=0x%02x, removed=0x%02x\n",
        (unsigned)buttons.added, (unsigned)buttons.removed);
    puts("Synthetic observations only; not measured hardware, a motion event or physical distance.");
    return ferror(stdout) ? 1 : 0;
}
