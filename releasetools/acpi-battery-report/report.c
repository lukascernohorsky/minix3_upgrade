/* Offline developer report over fixed, illustrative battery snapshots. */
#include <stdio.h>
#include <string.h>
#include "battery_metadata.h"

struct profile {
    const char *name;
    struct acpi_battery_observations observations;
    enum acpi_battery_unit design_unit;
    uint32_t design_raw;
};
static const struct profile profiles[] = {
    {"drain", {1,1,4400,3300,850,11200}, ACPI_BATTERY_MAH_MA, 5200},
    {"charge", {0,2,50000,40000,12000,11200}, ACPI_BATTERY_MWH_MW, 62500},
    {"unknown", {UINT32_MAX,UINT32_MAX,UINT32_MAX,UINT32_MAX,UINT32_MAX,11200},
        ACPI_BATTERY_UNIT_UNKNOWN, UINT32_MAX}
};
static const char *
unit_name(enum acpi_battery_unit unit)
{
    switch (unit) {
    case ACPI_BATTERY_MAH_MA: return "mAh/mA";
    case ACPI_BATTERY_MWH_MW: return "mWh/mW";
    case ACPI_BATTERY_UNIT_UNKNOWN: return "unknown";
    }
    return "unknown";
}
static const char *
flow_name(enum acpi_battery_flow flow)
{
    switch (flow) {
    case ACPI_BATTERY_IDLE: return "idle";
    case ACPI_BATTERY_DISCHARGING: return "discharging";
    case ACPI_BATTERY_CHARGING: return "charging";
    case ACPI_BATTERY_FLOW_UNKNOWN: return "unknown";
    }
    return "unknown";
}
static void
value(const char *label, bool known, uint64_t number)
{
    if (known)
        printf("%s: %llu\n", label, (unsigned long long)number);
    else
        printf("%s: unknown\n", label);
}
static void
usage(FILE *stream)
{
    fprintf(stream, "Usage: acpi-battery-report drain|charge|unknown\n");
}
int
main(int argc, char **argv)
{
    const struct profile *selected = NULL;
    struct acpi_battery_metadata battery;
    struct acpi_battery_duration drain, charge;
    struct acpi_battery_capacity_ratio ratio;
    struct acpi_battery_power_magnitude power;
    size_t i;

    if (argc == 2 && !strcmp(argv[1], "--help")) {
        usage(stdout);
        return 0;
    }
    if (argc == 2) {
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
    battery = acpi_battery_normalize(&selected->observations);
    drain = acpi_battery_nominal_discharge(&battery);
    charge = acpi_battery_nominal_charge(&battery);
    ratio = acpi_battery_last_full_design_ratio(&battery,
        selected->design_unit, selected->design_raw);
    power = acpi_battery_present_power(&battery);
    printf("Illustrative ACPI battery profile: %s\n", selected->name);
    printf("Capacity/rate units: %s\n", unit_name(battery.unit));
    printf("Reported flow: %s\n", flow_name(battery.flow));
    value("Historical last-full capacity", battery.last_full.known, battery.last_full.value);
    value("Remaining capacity", battery.remaining.known, battery.remaining.value);
    value("Reported present rate", battery.present_rate.known, battery.present_rate.value);
    value("Reported voltage (mV)", battery.voltage.known, battery.voltage.value);
    printf("Reported critical state: %s\n", !battery.critical_known ?
        "unknown" : battery.critical ? "yes" : "no");
    value("Remaining/full (%)", battery.percent_known, battery.percent);
    value("Nominal discharge (s)", drain.known, drain.seconds);
    value("Nominal charge to historical full (s)", charge.known, charge.seconds);
    value("Historical full/design (%)", ratio.known, ratio.percent);
    value("Present-power magnitude (uW)", power.known, power.microwatts);
    puts("Synthetic scalar metadata only; not measured hardware state or power policy.");
    return 0;
}
