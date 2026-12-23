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
