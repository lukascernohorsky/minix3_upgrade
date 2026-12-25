#ifndef MINIX_ACPI_THERMAL_METADATA_H
#define MINIX_ACPI_THERMAL_METADATA_H

#include <stdbool.h>
#include <stdint.h>

enum acpi_temperature_basis {
    ACPI_TEMPERATURE_BASIS_UNKNOWN,
    ACPI_TEMPERATURE_ABSOLUTE,
    ACPI_TEMPERATURE_RELATIVE
};

/* A separately obtained scalar observation. The caller establishes the
 * interpretation basis and availability; no AML method or sensor handle. */
struct acpi_temperature_observation {
    bool available;
    enum acpi_temperature_basis basis;
    uint64_t value;
};

struct acpi_thermal_metadata {
    bool known;
    uint32_t tenths_kelvin;
    int64_t hundredths_celsius;
};

struct acpi_thermal_metadata acpi_thermal_normalize(
    struct acpi_temperature_observation observation);

/* Difference of two independently supplied absolute observations only.
 * Zero change is distinct from unknown; no trend or trip policy. */
struct acpi_temperature_change {
    bool known;
    int64_t tenths_celsius;
};
struct acpi_temperature_change acpi_thermal_change(
    struct acpi_temperature_observation earlier,
    struct acpi_temperature_observation later);

/* Average over explicitly provided elapsed seconds, not a sensor trend. */
struct acpi_temperature_rate {
    bool known;
    int64_t hundredths_celsius_per_minute;
};
struct acpi_temperature_rate acpi_thermal_rate(
    struct acpi_temperature_observation earlier,
    struct acpi_temperature_observation later, uint32_t elapsed_seconds);

#endif
