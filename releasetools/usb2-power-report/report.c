/* Developer-only illustration of declared USB 2.0 configuration power. */
#include <stdio.h>
#include <string.h>
#include "usb2.h"

static const uint8_t keyboard[] = {
    9, 2, 34, 0, 1, 1, 0, 0xa0, 25,
    9, 4, 0, 0, 1, 3, 1, 1, 0,
    9, 0x21, 0x11, 0x01, 0, 1, 0x22, 63, 0,
    7, 5, 0x81, 3, 8, 0, 10
};
static const uint8_t hub[] = {
    9, 2, 25, 0, 1, 1, 0, 0xe0, 0,
    9, 4, 0, 0, 1, 9, 0, 0, 0,
    7, 5, 0x81, 3, 1, 0, 12
};
static const uint8_t storage[] = {
    9, 2, 32, 0, 1, 1, 0, 0x80, 250,
    9, 4, 0, 0, 2, 8, 6, 0x50, 0,
    7, 5, 0x81, 2, 64, 0, 0,
    7, 5, 0x02, 2, 64, 0, 0
};
static const uint8_t composite[] = {
    9, 2, 59, 0, 2, 1, 0, 0xc0, 25,
    9, 4, 0, 0, 1, 3, 1, 1, 0,
    9, 0x21, 0x11, 0x01, 0, 1, 0x22, 63, 0,
    7, 5, 0x81, 3, 8, 0, 10,
    9, 4, 1, 0, 1, 3, 1, 2, 0,
    9, 0x21, 0x11, 0x01, 0, 1, 0x22, 52, 0,
    7, 5, 0x82, 3, 8, 0, 10
};

struct profile {
    const char *name;
    const uint8_t *configuration;
    size_t size;
};

static const struct profile profiles[] = {
    { "keyboard", keyboard, sizeof(keyboard) },
    { "hub", hub, sizeof(hub) },
    { "storage", storage, sizeof(storage) },
    { "composite", composite, sizeof(composite) }
};

static void
usage(FILE *stream)
{
    fputs("Usage: usb2-power-report keyboard|hub|storage|composite\n", stream);
}

int
main(int argc, char **argv)
{
    struct usb2_configuration_power power;
    const struct profile *p = NULL;
    size_t i;

    if (argc == 2 && !strcmp(argv[1], "--help")) {
        usage(stdout);
        return 0;
    }
    if (argc == 2) {
        for (i = 0; i < sizeof(profiles)/sizeof(profiles[0]); i++) {
            if (!strcmp(argv[1], profiles[i].name)) {
                p = &profiles[i];
                break;
            }
        }
    }
    if (!p) {
        usage(stderr);
        return 2;
    }
    if (usb2_configuration_power(p->configuration, p->size, &power) != USB2_OK) {
        fputs("Unable to decode illustrative profile.\n", stderr);
        return 1;
    }
    printf("Illustrative USB2 profile: %s\n", p->name);
    printf("Declared self-powered: %s\n", power.self_powered ? "yes" : "no");
    printf("Declared remote wakeup support: %s\n", power.remote_wakeup ? "yes" : "no");
    printf("Declared maximum bus current (mA): %u\n", (unsigned)power.max_bus_current_ma);
    puts("Synthetic descriptor metadata only; not measured current or a power decision.");
    return 0;
}
