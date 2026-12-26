#ifndef MINIX_ACPI_BATTERY_METADATA_H
#define MINIX_ACPI_BATTERY_METADATA_H

#include <stdbool.h>
#include <stdint.h>

enum acpi_battery_unit {
    ACPI_BATTERY_UNIT_UNKNOWN,
    ACPI_BATTERY_MWH_MW,
    ACPI_BATTERY_MAH_MA
};

enum acpi_battery_flow {
    ACPI_BATTERY_FLOW_UNKNOWN,
    ACPI_BATTERY_IDLE,
    ACPI_BATTERY_DISCHARGING,
    ACPI_BATTERY_CHARGING
};

/* Already obtained scalar observations from a rechargeable control-method
 * battery. No AML object or hardware handle is accepted. */
struct acpi_battery_observations {
    uint32_t power_unit, state, last_full, remaining, present_rate, voltage;
};

struct acpi_battery_value {
    bool known;
    uint32_t value;
};

struct acpi_battery_metadata {
    enum acpi_battery_unit unit;
    enum acpi_battery_flow flow;
    struct acpi_battery_value last_full, remaining, present_rate, voltage;
    bool critical_known, critical;
    bool percent_known;
    uint8_t percent;
};

struct acpi_battery_metadata acpi_battery_normalize(
    const struct acpi_battery_observations *observations);

/* Constant-rate diagnostic projection only, never a power policy input.
 * A known result of zero differs from an unavailable estimate. */
struct acpi_battery_duration {
    bool known;
    uint64_t seconds;
};

struct acpi_battery_duration acpi_battery_nominal_discharge(
    const struct acpi_battery_metadata *battery);

/* Constant-rate diagnostic projection to historical last-full capacity. */
struct acpi_battery_duration acpi_battery_nominal_charge(
    const struct acpi_battery_metadata *battery);

/* Diagnostic historical full/design capacity ratio, truncated to percent.
 * The caller establishes the design observation's origin and units.
 * A value above 100 is retained; not a battery health decision. */
struct acpi_battery_capacity_ratio {
    bool known;
    uint64_t percent;
};
struct acpi_battery_capacity_ratio acpi_battery_last_full_design_ratio(
    const struct acpi_battery_metadata *battery,
    enum acpi_battery_unit design_unit, uint32_t design_raw);

/* Magnitude of the reported present rate in microwatts. Charge-unit
 * snapshots also require known voltage; no direction or policy inferred. */
struct acpi_battery_power_magnitude {
    bool known;
    uint64_t microwatts;
};
struct acpi_battery_power_magnitude acpi_battery_present_power(
    const struct acpi_battery_metadata *battery);

/* Weighted diagnostic for two independently identified rechargeable packs,
 * both reporting energy (mWh). Caller establishes identity and freshness. */
struct acpi_battery_energy_pair {
    bool known;
    uint64_t last_full_mwh, remaining_mwh;
    uint8_t percent;
};
struct acpi_battery_energy_pair acpi_battery_energy_pair_summary(
    const struct acpi_battery_metadata *first,
    const struct acpi_battery_metadata *second);

/* Sum observed discharge rates of two simultaneous, independently identified
 * energy-unit packs. Both must report discharging and positive known rates.
 * This is a sampled magnitude, not a runtime estimate or power policy. */
struct acpi_battery_pair_rate {
    bool known;
    uint64_t milliwatts;
};
struct acpi_battery_pair_rate acpi_battery_discharge_pair_rate(
    const struct acpi_battery_metadata *first,
    const struct acpi_battery_metadata *second);

/* Constant aggregate-rate projection for independently identified mWh packs.
 * Neither actual runtime nor a criterion for charging or power policy. */
struct acpi_battery_duration acpi_battery_nominal_pair_discharge(
    const struct acpi_battery_metadata *first,
    const struct acpi_battery_metadata *second);

#endif
