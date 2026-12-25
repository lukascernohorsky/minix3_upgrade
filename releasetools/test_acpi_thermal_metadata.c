#include <assert.h>
#include <stdio.h>
#include "thermal_metadata.h"

int
main(void)
{
    struct acpi_temperature_observation observation = {
        true, ACPI_TEMPERATURE_ABSOLUTE, 3000
    };
    struct acpi_thermal_metadata temperature;
    struct acpi_temperature_change change;
    struct acpi_temperature_rate rate;
    struct acpi_temperature_observation earlier = {
        true, ACPI_TEMPERATURE_ABSOLUTE, 3000
    };

    temperature = acpi_thermal_normalize(observation);
    assert(temperature.known && temperature.tenths_kelvin == 3000);
    assert(temperature.hundredths_celsius == 2685);

    observation.value = 3281; /* 328.1 K = 54.95 deg C. */
    temperature = acpi_thermal_normalize(observation);
    assert(temperature.known && temperature.hundredths_celsius == 5495);

    observation.value = 2632; /* 263.2 K = -9.95 deg C. */
    temperature = acpi_thermal_normalize(observation);
    assert(temperature.known && temperature.hundredths_celsius == -995);

    observation.value = 2732;
    temperature = acpi_thermal_normalize(observation);
    assert(temperature.known && temperature.hundredths_celsius == 5);

    /* A relative thermal-zone observation lacks a Celsius zero basis. */
    observation.basis = ACPI_TEMPERATURE_RELATIVE;
    observation.value = 200;
    temperature = acpi_thermal_normalize(observation);
    assert(!temperature.known);

    observation.basis = ACPI_TEMPERATURE_BASIS_UNKNOWN;
    temperature = acpi_thermal_normalize(observation);
    assert(!temperature.known);

    /* Unavailable observation is not a measurement of absolute zero. */
    observation.available = false;
    observation.basis = ACPI_TEMPERATURE_ABSOLUTE;
    observation.value = 0;
    temperature = acpi_thermal_normalize(observation);
    assert(!temperature.known);

    observation.available = true;
    observation.value = UINT32_MAX;
    temperature = acpi_thermal_normalize(observation);
    assert(!temperature.known);
    observation.value = 3015;
    change = acpi_thermal_change(earlier, observation);
    assert(change.known && change.tenths_celsius == 15);
    change = acpi_thermal_change(observation, earlier);
    assert(change.known && change.tenths_celsius == -15);
    change = acpi_thermal_change(earlier, earlier);
    assert(change.known && change.tenths_celsius == 0);
    observation.available = false;
    assert(!acpi_thermal_change(earlier, observation).known);
    assert(!acpi_thermal_change(observation, earlier).known);
    observation.available = true;
    observation.basis = ACPI_TEMPERATURE_RELATIVE;
    assert(!acpi_thermal_change(earlier, observation).known);
    observation.basis = ACPI_TEMPERATURE_ABSOLUTE;
    observation.value = 2700;
    change = acpi_thermal_change(earlier, observation);
    assert(change.known && change.tenths_celsius == -300);
    rate = acpi_thermal_rate(earlier, observation, 30);
    assert(rate.known && rate.hundredths_celsius_per_minute == -6000);
    observation.value = 3015;
    rate = acpi_thermal_rate(earlier, observation, 30);
    assert(rate.known && rate.hundredths_celsius_per_minute == 300);
    rate = acpi_thermal_rate(observation, earlier, 30);
    assert(rate.known && rate.hundredths_celsius_per_minute == -300);
    rate = acpi_thermal_rate(earlier, observation, 120);
    assert(rate.known && rate.hundredths_celsius_per_minute == 75);
    rate = acpi_thermal_rate(earlier, earlier, 1);
    assert(rate.known && rate.hundredths_celsius_per_minute == 0);
    observation.value = 3001;
    rate = acpi_thermal_rate(earlier, observation, 7);
    assert(rate.known && rate.hundredths_celsius_per_minute == 85);
    rate = acpi_thermal_rate(observation, earlier, 7);
    assert(rate.known && rate.hundredths_celsius_per_minute == -85);
    assert(!acpi_thermal_rate(earlier, observation, 0).known);
    observation.available = false;
    assert(!acpi_thermal_rate(earlier, observation, 30).known);
    observation.available = true;
    observation.basis = ACPI_TEMPERATURE_RELATIVE;
    assert(!acpi_thermal_rate(earlier, observation, 30).known);
    puts("ACPI absolute temperature and unavailable basis metadata passed");
    return 0;
}
