/* Independent CPU-only MINIX conversion of ACPI 6.5 chapter 11
 * absolute temperature observations. NetBSD 11 acpi_tz.c was a reference
 * cross-check, with original notice reproduced in THERMAL-NOTICES.md.
 * No thermal policy, AML, hardware or power management.
 */
#include "thermal_metadata.h"

struct acpi_thermal_metadata
acpi_thermal_normalize(struct acpi_temperature_observation observation)
{
    struct acpi_thermal_metadata value = { false, 0, 0 };

    /* Only established absolute observations are convertible here.
     * Reserve the legacy NetBSD invalid scalar and avoid truncating
     * the caller's full-width value into our raw 32-bit representation. */
    if (!observation.available ||
        observation.basis != ACPI_TEMPERATURE_ABSOLUTE ||
        observation.value >= UINT32_MAX)
        return value;

    value.tenths_kelvin = (uint32_t)observation.value;
    /* Exact unit conversion of the represented scalar, not additional
     * sensor precision. Use signed 64-bit arithmetic for both models. */
    value.hundredths_celsius = (int64_t)value.tenths_kelvin *
        INT64_C(10) - INT64_C(27315);
    value.known = true;
    return value;
}

struct acpi_temperature_change
acpi_thermal_change(struct acpi_temperature_observation earlier,
    struct acpi_temperature_observation later)
{
    struct acpi_temperature_change change = { false, 0 };
    struct acpi_thermal_metadata before = acpi_thermal_normalize(earlier);
    struct acpi_thermal_metadata after = acpi_thermal_normalize(later);

    if (before.known && after.known) {
        /* Celsius and Kelvin differences have the same unit scale;
         * the absolute Celsius offset cancels. */
        change.tenths_celsius = (int64_t)after.tenths_kelvin -
            (int64_t)before.tenths_kelvin;
        change.known = true;
    }
    return change;
}

struct acpi_temperature_rate
acpi_thermal_rate(struct acpi_temperature_observation earlier,
    struct acpi_temperature_observation later, uint32_t elapsed_seconds)
{
    struct acpi_temperature_rate rate = { false, 0 };
    struct acpi_temperature_change change = acpi_thermal_change(earlier, later);

    if (change.known && elapsed_seconds != 0) {
        /* Raw difference is bounded to UINT32_MAX-1; multiply by 600
         * in signed 64-bit arithmetic, truncating toward zero. */
        rate.hundredths_celsius_per_minute =
            change.tenths_celsius * INT64_C(600) / elapsed_seconds;
        rate.known = true;
    }
    return rate;
}
