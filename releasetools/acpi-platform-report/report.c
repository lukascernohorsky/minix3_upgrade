/* Offline report over fixed, independently supplied scalar observations. */
#include <stdio.h>
#include <string.h>
#include "power_status_metadata.h"
#include "thermal_metadata.h"

struct profile {
    const char *name;
    struct acpi_status_observation adapter, lid;
    struct acpi_temperature_observation temperature, earlier;
};
static const struct profile profiles[] = {
    {"desk", {true,1}, {true,1}, {true,ACPI_TEMPERATURE_ABSOLUTE,3000}, {true,ACPI_TEMPERATURE_ABSOLUTE,2985}},
    {"closed", {true,0}, {true,0}, {true,ACPI_TEMPERATURE_ABSOLUTE,2731}, {true,ACPI_TEMPERATURE_ABSOLUTE,2740}},
    {"unknown", {false,0}, {false,0}, {true,ACPI_TEMPERATURE_RELATIVE,3000}, {true,ACPI_TEMPERATURE_ABSOLUTE,2990}}
};
static const char *
adapter_name(enum acpi_adapter_status status)
{
    switch (status) {
    case ACPI_ADAPTER_ONLINE: return "online";
    case ACPI_ADAPTER_OFFLINE: return "offline";
    case ACPI_ADAPTER_UNKNOWN: return "unknown";
    }
    return "unknown";
}
static const char *
lid_name(enum acpi_lid_status status)
{
    switch (status) {
    case ACPI_LID_OPEN: return "open";
    case ACPI_LID_CLOSED: return "closed";
    case ACPI_LID_UNKNOWN: return "unknown";
    }
    return "unknown";
}
static void
usage(FILE *stream)
{
    fprintf(stream, "Usage: acpi-platform-report desk|closed|unknown [--change|--rate]\n");
}
int
main(int argc, char **argv)
{
    const struct profile *selected = NULL;
    struct acpi_power_status_metadata status;
    struct acpi_thermal_metadata thermal;
    size_t i;

    if (argc == 2 && !strcmp(argv[1], "--help")) {
        usage(stdout);
        return 0;
    }
    if (argc == 2 || (argc == 3 && (!strcmp(argv[2], "--change") || !strcmp(argv[2], "--rate")))) {
        for (i = 0; i < sizeof(profiles)/sizeof(profiles[0]); i++) {
            if (!strcmp(argv[1], profiles[i].name)) {
                selected = &profiles[i];
                break;
            }
        }
    }
    if (!selected) {
        usage(stderr);
        return 2;
    }
    status = acpi_power_status_normalize(selected->adapter, selected->lid);
    thermal = acpi_thermal_normalize(selected->temperature);
    printf("Illustrative ACPI platform profile: %s\n", selected->name);
    printf("Reported adapter: %s\n", adapter_name(status.adapter));
    printf("Reported lid: %s\n", lid_name(status.lid));
    if (thermal.known) {
        /* Normalizer's 32-bit raw range makes signed negation representable. */
        uint64_t magnitude = (uint64_t)(thermal.hundredths_celsius < 0 ?
            -thermal.hundredths_celsius : thermal.hundredths_celsius);
        printf("Reported absolute temperature (tenths K): %lu\n",
            (unsigned long)thermal.tenths_kelvin);
        printf("Converted temperature (C): %s%llu.%02llu\n",
            thermal.hundredths_celsius < 0 ? "-" : "",
            (unsigned long long)(magnitude/100), (unsigned long long)(magnitude%100));
    } else {
        puts("Reported absolute temperature (tenths K): unknown");
        puts("Converted temperature (C): unknown");
    }
    if (argc == 3 && !strcmp(argv[2], "--change")) {
        struct acpi_temperature_change change = acpi_thermal_change(
            selected->earlier, selected->temperature);
        if (change.known) {
            uint64_t magnitude = (uint64_t)(change.tenths_celsius < 0 ?
                -change.tenths_celsius : change.tenths_celsius);
            printf("Temperature change (C): %s%llu.%llu\n",
                change.tenths_celsius < 0 ? "-" : "",
                (unsigned long long)(magnitude/10), (unsigned long long)(magnitude%10));
        } else {
            puts("Temperature change (C): unknown");
        }
    }
    if (argc == 3 && !strcmp(argv[2], "--rate")) {
        struct acpi_temperature_rate rate = acpi_thermal_rate(
            selected->earlier, selected->temperature, 30);
        if (rate.known)
            printf("Average temperature change (hundredths C/min, illustrative 30 s): %lld\n",
                (long long)rate.hundredths_celsius_per_minute);
        else
            puts("Average temperature change (hundredths C/min, illustrative 30 s): unknown");
    }
    puts("Synthetic scalar metadata only; not measured hardware state or power/thermal policy.");
    return ferror(stdout) ? 1 : 0;
}
