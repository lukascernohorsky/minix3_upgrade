/* Developer report for synthetic, independent chip identity observations. */
#include <stdio.h>
#include <string.h>
#include "ral_metadata.h"

struct profile {
    const char *name;
    uint16_t vendor, product;
    bool mac_available, rf_available;
    uint32_t mac, rf;
};

static const struct profile profiles[] = {
    {"eee-example", 0x1814, 0x0781, true, true, 0x28600100U, 1},
    {"edimax-example", 0x1432, 0x7708, true, true, 0x28600200U, 2},
    {"pci-only", 0x1814, 0x0601, false, false, 0, 0},
    {"unclassified", 0x1814, 0x3090, true, true, 0x30900100U, 5}
};

static void
usage(FILE *stream)
{
    fputs("Usage: ral-metadata-report eee-example|edimax-example|pci-only|unclassified\n",
        stream);
}

int
main(int argc, char **argv)
{
    static const char *const products[] = {
        "unknown", "RT2760", "RT2790", "RT2860", "RT2890"
    };
    static const char *const brands[] = {
        "unknown", "Ralink", "Edimax"
    };
    static const char *const radios[] = {
        "unknown", "RT2820", "RT2850", "RT2720", "RT2750"
    };
    static const char *const bands[] = {
        "unspecified", "single-band", "dual-band"
    };
    const struct profile *p = NULL;
    struct ral_product_metadata product;
    size_t i;

    if (argc == 2 && !strcmp(argv[1], "--help")) {
        usage(stdout);
        return 0;
    }
    if (argc == 2)
        for (i = 0; i < sizeof(profiles)/sizeof(profiles[0]); ++i)
            if (!strcmp(argv[1], profiles[i].name))
                p = &profiles[i];
    if (!p) {
        usage(stderr);
        return 2;
    }
    product = ral_metadata_product(p->vendor, p->product);
    printf("Illustrative profile: %s\n", p->name);
    printf("PCI label: %04x:%04x %s %s\n", (unsigned)product.vendor_id,
        (unsigned)product.product_id, brands[product.brand], products[product.model]);
    if (p->mac_available) {
        struct ral_mac_identity mac = ral_metadata_mac_identity(p->mac);
        printf("MAC version: %04x; revision: %04x\n",
            (unsigned)mac.version, (unsigned)mac.revision);
    } else {
        puts("MAC: unavailable");
    }
    if (p->rf_available) {
        struct ral_rf_metadata rf = ral_metadata_rf(p->rf);
        printf("RF code: %lu; reference: %s; nominal band: %s\n",
            (unsigned long)rf.raw_code, radios[rf.model], bands[rf.band_hint]);
        if (rf.model != RAL_RF_UNKNOWN)
            printf("Nominal chains: TX %u, RX %u\n",
                (unsigned)rf.nominal_tx, (unsigned)rf.nominal_rx);
        else
            puts("Nominal chains: unknown");
    } else {
        puts("RF: unavailable");
    }
    puts("Synthetic identity metadata only; not measured hardware or operating capabilities.");
    return ferror(stdout) ? 1 : 0;
}
