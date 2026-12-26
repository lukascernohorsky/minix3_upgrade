#include <assert.h>
#include <stdio.h>
#include "battery_metadata.h"

int
main(void)
{
    struct acpi_battery_observations observations = {
        1, 1, 4400, 3300, 850, 11200
    };
    struct acpi_battery_metadata battery, second;
    struct acpi_battery_observations other_observations;
    struct acpi_battery_energy_pair pair;
    struct acpi_battery_duration duration;
    struct acpi_battery_pair_rate pair_rate;
    struct acpi_battery_capacity_ratio ratio;
    struct acpi_battery_power_magnitude power;

    battery = acpi_battery_normalize(&observations);
    assert(battery.unit == ACPI_BATTERY_MAH_MA);
    assert(battery.flow == ACPI_BATTERY_DISCHARGING);
    assert(battery.last_full.known && battery.last_full.value == 4400);
    assert(battery.remaining.known && battery.remaining.value == 3300);
    assert(battery.present_rate.known && battery.present_rate.value == 850);
    assert(battery.voltage.known && battery.voltage.value == 11200);
    assert(battery.critical_known && !battery.critical);
    assert(battery.percent_known && battery.percent == 75);
    power = acpi_battery_present_power(&battery);
    assert(power.known && power.microwatts == UINT64_C(9520000));
    ratio = acpi_battery_last_full_design_ratio(&battery, ACPI_BATTERY_MAH_MA, 5200);
    assert(ratio.known && ratio.percent == 84);
    ratio = acpi_battery_last_full_design_ratio(&battery, ACPI_BATTERY_MAH_MA, 4400);
    assert(ratio.known && ratio.percent == 100);
    ratio = acpi_battery_last_full_design_ratio(&battery, ACPI_BATTERY_MAH_MA, 4000);
    assert(ratio.known && ratio.percent == 110);
    ratio = acpi_battery_last_full_design_ratio(&battery, ACPI_BATTERY_MWH_MW, 5200);
    assert(!ratio.known);
    ratio = acpi_battery_last_full_design_ratio(&battery, ACPI_BATTERY_MAH_MA, UINT32_MAX);
    assert(!ratio.known);
    ratio = acpi_battery_last_full_design_ratio(&battery, ACPI_BATTERY_MAH_MA, 0);
    assert(!ratio.known);
    duration = acpi_battery_nominal_discharge(&battery);
    assert(duration.known && duration.seconds == 13976);
    duration = acpi_battery_nominal_charge(&battery);
    assert(!duration.known);

    observations.state = 2;
    battery = acpi_battery_normalize(&observations);
    duration = acpi_battery_nominal_charge(&battery);
    assert(duration.known && duration.seconds == 4658);

    observations.power_unit = 0;
    observations.state = 2;
    observations.last_full = 50000;
    observations.remaining = 40000;
    observations.present_rate = 12000;
    battery = acpi_battery_normalize(&observations);
    assert(battery.unit == ACPI_BATTERY_MWH_MW && battery.flow == ACPI_BATTERY_CHARGING);
    assert(battery.present_rate.known && battery.present_rate.value == 12000);
    power = acpi_battery_present_power(&battery);
    assert(power.known && power.microwatts == UINT64_C(12000000));
    assert(battery.percent_known && battery.percent == 80);
    ratio = acpi_battery_last_full_design_ratio(&battery, ACPI_BATTERY_MWH_MW, 62500);
    assert(ratio.known && ratio.percent == 80);
    ratio = acpi_battery_last_full_design_ratio(&battery, ACPI_BATTERY_MAH_MA, 62500);
    assert(!ratio.known);
    duration = acpi_battery_nominal_charge(&battery);
    assert(duration.known && duration.seconds == 3000);
    duration = acpi_battery_nominal_discharge(&battery);
    assert(!duration.known);

    observations.state = 1;
    battery = acpi_battery_normalize(&observations);
    duration = acpi_battery_nominal_discharge(&battery);
    assert(duration.known && duration.seconds == 12000);

    observations.state = 0;
    observations.remaining = observations.last_full;
    observations.present_rate = 0;
    battery = acpi_battery_normalize(&observations);
    assert(battery.flow == ACPI_BATTERY_IDLE && battery.percent == 100);
    assert(battery.present_rate.known && battery.present_rate.value == 0);
    power = acpi_battery_present_power(&battery);
    assert(power.known && power.microwatts == 0);
    duration = acpi_battery_nominal_charge(&battery);
    assert(!duration.known);
    duration = acpi_battery_nominal_discharge(&battery);
    assert(!duration.known);

    /* At the historical full capacity, a positive charge rate yields
     * known zero time to that historical value, not a charging decision. */
    observations.state = 2;
    observations.present_rate = 850;
    battery = acpi_battery_normalize(&observations);
    duration = acpi_battery_nominal_charge(&battery);
    assert(duration.known && duration.seconds == 0);

    observations.present_rate = 0;
    battery = acpi_battery_normalize(&observations);
    duration = acpi_battery_nominal_charge(&battery);
    assert(!duration.known);

    /* A sampled rate of zero does not establish an infinite run time. */
    observations.state = 1;
    battery = acpi_battery_normalize(&observations);
    duration = acpi_battery_nominal_discharge(&battery);
    assert(!duration.known);

    observations.state = 5;
    observations.remaining = 0;
    observations.present_rate = 850;
    battery = acpi_battery_normalize(&observations);
    assert(battery.flow == ACPI_BATTERY_DISCHARGING);
    assert(battery.critical_known && battery.critical);
    assert(battery.remaining.known && battery.percent_known && battery.percent == 0);
    duration = acpi_battery_nominal_discharge(&battery);
    assert(duration.known && duration.seconds == 0);

    observations.state = UINT32_MAX;
    observations.remaining = UINT32_MAX;
    observations.present_rate = UINT32_MAX;
    battery = acpi_battery_normalize(&observations);
    assert(battery.flow == ACPI_BATTERY_FLOW_UNKNOWN && !battery.critical_known);
    assert(!battery.remaining.known && !battery.present_rate.known);
    power = acpi_battery_present_power(&battery);
    assert(!power.known);
    assert(!battery.percent_known && battery.last_full.known);
    duration = acpi_battery_nominal_discharge(&battery);
    assert(!duration.known);

    /* Unit is unavailable but the independent voltage is still known. */
    observations.power_unit = UINT32_MAX;
    observations.state = 0;
    observations.remaining = 10000;
    observations.present_rate = 0;
    battery = acpi_battery_normalize(&observations);
    assert(battery.unit == ACPI_BATTERY_UNIT_UNKNOWN);
    power = acpi_battery_present_power(&battery);
    assert(!power.known);
    assert(!battery.last_full.known && !battery.remaining.known &&
        !battery.present_rate.known && !battery.percent_known);
    ratio = acpi_battery_last_full_design_ratio(&battery, ACPI_BATTERY_MWH_MW, 62500);
    assert(!ratio.known);
    assert(battery.voltage.known && battery.voltage.value == 11200);
    duration = acpi_battery_nominal_discharge(&battery);
    assert(!duration.known);

    observations.power_unit = 0;
    observations.last_full = UINT32_MAX;
    observations.state = 1;
    observations.present_rate = 5000;
    battery = acpi_battery_normalize(&observations);
    assert(battery.remaining.known && !battery.last_full.known &&
        !battery.percent_known);
    ratio = acpi_battery_last_full_design_ratio(&battery, ACPI_BATTERY_MWH_MW, 62500);
    assert(!ratio.known);
    /* Last-full capacity is needed for percentage, not a drain estimate. */
    duration = acpi_battery_nominal_discharge(&battery);
    assert(duration.known && duration.seconds == 7200);

    observations.state = 2;
    battery = acpi_battery_normalize(&observations);
    duration = acpi_battery_nominal_charge(&battery);
    assert(!duration.known); /* Historical full capacity not available. */

    /* When an old last-full measurement and current remaining differ in
     * this direction, there is no estimate to the historical value. */
    observations.last_full = 9500;
    battery = acpi_battery_normalize(&observations);
    duration = acpi_battery_nominal_charge(&battery);
    assert(!duration.known);
    observations.last_full = 0;
    observations.remaining = 0;
    battery = acpi_battery_normalize(&observations);
    ratio = acpi_battery_last_full_design_ratio(&battery, ACPI_BATTERY_MWH_MW, 50000);
    assert(ratio.known && ratio.percent == 0);
    observations = (struct acpi_battery_observations){1, 1, 4400, 3300, 850,
        UINT32_MAX};
    battery = acpi_battery_normalize(&observations);
    power = acpi_battery_present_power(&battery);
    assert(!power.known);
    observations.power_unit = 0;
    observations.present_rate = 9520;
    battery = acpi_battery_normalize(&observations);
    power = acpi_battery_present_power(&battery);
    assert(power.known && power.microwatts == UINT64_C(9520000));
    observations.power_unit = 1;
    observations.voltage = 11200;
    observations.present_rate = 0;
    battery = acpi_battery_normalize(&observations);
    power = acpi_battery_present_power(&battery);
    assert(power.known && power.microwatts == 0);
    /* Two normal independent mWh observations; weighted by energy. */
    observations = (struct acpi_battery_observations){0, 1, 50000, 40000, 12000, 11200};
    other_observations = (struct acpi_battery_observations){0, 0, 20000, 5000, 0, 7400};
    battery = acpi_battery_normalize(&observations);
    second = acpi_battery_normalize(&other_observations);
    pair = acpi_battery_energy_pair_summary(&battery, &second);
    assert(pair.known && pair.last_full_mwh == 70000 &&
        pair.remaining_mwh == 45000 && pair.percent == 64);
    pair = acpi_battery_energy_pair_summary(&second, &battery);
    assert(pair.known && pair.last_full_mwh == 70000 &&
        pair.remaining_mwh == 45000 && pair.percent == 64);

    observations.remaining = 0;
    other_observations.remaining = 0;
    battery = acpi_battery_normalize(&observations);
    second = acpi_battery_normalize(&other_observations);
    pair = acpi_battery_energy_pair_summary(&battery, &second);
    assert(pair.known && pair.remaining_mwh == 0 && pair.percent == 0);
    observations.remaining = 50000;
    battery = acpi_battery_normalize(&observations);
    pair = acpi_battery_energy_pair_summary(&battery, &second);
    assert(pair.known && pair.remaining_mwh == 50000 && pair.percent == 71);
    other_observations.remaining = 20000;
    second = acpi_battery_normalize(&other_observations);
    pair = acpi_battery_energy_pair_summary(&battery, &second);
    assert(pair.known && pair.remaining_mwh == 70000 && pair.percent == 100);

    /* Valid large energy observations exercise full-width arithmetic. */
    observations.last_full = observations.remaining = UINT32_C(0x7fffffff);
    other_observations.last_full = other_observations.remaining = UINT32_C(0x7fffffff);
    battery = acpi_battery_normalize(&observations);
    second = acpi_battery_normalize(&other_observations);
    pair = acpi_battery_energy_pair_summary(&battery, &second);
    assert(pair.known && pair.last_full_mwh == UINT64_C(4294967294) &&
        pair.remaining_mwh == UINT64_C(4294967294) && pair.percent == 100);

    /* Unavailable or incomparable energy metadata produces no partial sum. */
    other_observations = (struct acpi_battery_observations){1, 0, 20000, 5000, 0, 7400};
    second = acpi_battery_normalize(&other_observations);
    pair = acpi_battery_energy_pair_summary(&battery, &second);
    assert(!pair.known && pair.last_full_mwh == 0 && pair.remaining_mwh == 0);
    other_observations.power_unit = 0;
    other_observations.last_full = UINT32_MAX;
    second = acpi_battery_normalize(&other_observations);
    assert(!acpi_battery_energy_pair_summary(&battery, &second).known);
    other_observations.last_full = 20000;
    other_observations.remaining = UINT32_MAX;
    second = acpi_battery_normalize(&other_observations);
    assert(!acpi_battery_energy_pair_summary(&battery, &second).known);
    other_observations.last_full = 0;
    other_observations.remaining = 0;
    second = acpi_battery_normalize(&other_observations);
    assert(!acpi_battery_energy_pair_summary(&battery, &second).known);
    other_observations.last_full = 10000;
    other_observations.remaining = 12000;
    second = acpi_battery_normalize(&other_observations);
    assert(!acpi_battery_energy_pair_summary(&battery, &second).known);
    assert(!acpi_battery_energy_pair_summary(&battery, &battery).known);
    assert(!acpi_battery_energy_pair_summary(&battery, NULL).known);
    assert(!acpi_battery_energy_pair_summary(NULL, &battery).known);

    observations = (struct acpi_battery_observations){0, 1, 50000, 40000, 12000, 11200};
    other_observations = (struct acpi_battery_observations){0, 1, 20000, 5000, 3000, 7400};
    battery = acpi_battery_normalize(&observations);
    second = acpi_battery_normalize(&other_observations);
    pair_rate = acpi_battery_discharge_pair_rate(&battery, &second);
    assert(pair_rate.known && pair_rate.milliwatts == 15000);
    pair_rate = acpi_battery_discharge_pair_rate(&second, &battery);
    assert(pair_rate.known && pair_rate.milliwatts == 15000);
    duration = acpi_battery_nominal_pair_discharge(&battery, &second);
    assert(duration.known && duration.seconds == 10800);
    duration = acpi_battery_nominal_pair_discharge(&second, &battery);
    assert(duration.known && duration.seconds == 10800);
    /* Rate is independently sampled and does not require capacity data. */
    other_observations.last_full = other_observations.remaining = UINT32_MAX;
    second = acpi_battery_normalize(&other_observations);
    assert(acpi_battery_discharge_pair_rate(&battery, &second).milliwatts == 15000);
    duration = acpi_battery_nominal_pair_discharge(&battery, &second);
    assert(!duration.known && duration.seconds == 0);
    /* Valid high rates retain the full-width sum. */
    observations.present_rate = other_observations.present_rate = UINT32_C(0x7fffffff);
    battery = acpi_battery_normalize(&observations);
    second = acpi_battery_normalize(&other_observations);
    assert(acpi_battery_discharge_pair_rate(&battery, &second).milliwatts == UINT64_C(4294967294));
    other_observations.state = 2;
    second = acpi_battery_normalize(&other_observations);
    assert(!acpi_battery_discharge_pair_rate(&battery, &second).known);
    other_observations.state = 0;
    second = acpi_battery_normalize(&other_observations);
    assert(!acpi_battery_discharge_pair_rate(&battery, &second).known);
    other_observations.state = 1;
    other_observations.present_rate = 0;
    second = acpi_battery_normalize(&other_observations);
    assert(!acpi_battery_discharge_pair_rate(&battery, &second).known);
    other_observations.present_rate = UINT32_MAX;
    second = acpi_battery_normalize(&other_observations);
    assert(!acpi_battery_discharge_pair_rate(&battery, &second).known);
    other_observations.present_rate = 3000;
    other_observations.power_unit = 1;
    second = acpi_battery_normalize(&other_observations);
    assert(!acpi_battery_discharge_pair_rate(&battery, &second).known);
    assert(!acpi_battery_discharge_pair_rate(&battery, &battery).known);
    assert(!acpi_battery_discharge_pair_rate(&battery, NULL).known);

    assert(!acpi_battery_nominal_pair_discharge(&battery, &second).known);
    assert(!acpi_battery_nominal_pair_discharge(&battery, &battery).known);
    assert(!acpi_battery_nominal_pair_discharge(&battery, NULL).known);
    assert(!acpi_battery_nominal_pair_discharge(NULL, &battery).known);
    observations = (struct acpi_battery_observations){0, 1, UINT32_MAX, 0, 1, 11200};
    other_observations = observations;
    battery = acpi_battery_normalize(&observations);
    second = acpi_battery_normalize(&other_observations);
    duration = acpi_battery_nominal_pair_discharge(&battery, &second);
    assert(duration.known && duration.seconds == 0);
    observations.remaining = other_observations.remaining = UINT32_C(0x7fffffff);
    battery = acpi_battery_normalize(&observations);
    second = acpi_battery_normalize(&other_observations);
    duration = acpi_battery_nominal_pair_discharge(&battery, &second);
    assert(duration.known && duration.seconds == UINT64_C(7730941129200));
    other_observations.state = 0;
    second = acpi_battery_normalize(&other_observations);
    assert(!acpi_battery_nominal_pair_discharge(&battery, &second).known);
    other_observations.state = 2;
    second = acpi_battery_normalize(&other_observations);
    assert(!acpi_battery_nominal_pair_discharge(&battery, &second).known);

    puts("ACPI battery ordinary observations, nominal estimates, ratio, power magnitude and weighted energy pair passed");
    return 0;
}
