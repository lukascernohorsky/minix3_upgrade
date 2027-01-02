/* Independent CPU-only MINIX implementation from ACPI 6.5 section 10
 * battery scalar field definitions. NetBSD 11 acpi_bat.c was a reference
 * cross-check only; upstream source notices reproduced in BATTERY-NOTICES.md.
 * No ACPI object evaluation, power management, or hardware code.
 */
#include "battery_metadata.h"

static struct acpi_battery_value
battery_value(uint32_t raw, bool unit_known)
{
    struct acpi_battery_value value = { false, 0 };

    /* Unknown (all ones) and values outside the specified scalar range
     * are not measured zero. */
    if (unit_known && raw <= UINT32_C(0x7fffffff)) {
        value.known = true;
        value.value = raw;
    }
    return value;
}

struct acpi_battery_metadata
acpi_battery_normalize(const struct acpi_battery_observations *observations)
{
    struct acpi_battery_metadata value = { .unit = ACPI_BATTERY_UNIT_UNKNOWN };
    bool unit_known;

    if (!observations)
        return value;
    switch (observations->power_unit) {
    case 0:
        value.unit = ACPI_BATTERY_MWH_MW;
        break;
    case 1:
        value.unit = ACPI_BATTERY_MAH_MA;
        break;
    default:
        value.unit = ACPI_BATTERY_UNIT_UNKNOWN;
        break;
    }

    unit_known = value.unit != ACPI_BATTERY_UNIT_UNKNOWN;
    value.last_full = battery_value(observations->last_full, unit_known);
    value.remaining = battery_value(observations->remaining, unit_known);
    value.present_rate = battery_value(observations->present_rate, unit_known);
    value.voltage = battery_value(observations->voltage, true);

    /* Decode only the basic _BST state. Do not equate neither bit with
     * AC power or battery presence, and do not resolve conflicting flow. */
    if ((observations->state & ~UINT32_C(7)) == 0) {
        value.critical_known = true;
        value.critical = (observations->state & 4U) != 0;
        switch (observations->state & 3U) {
        case 0:
            value.flow = ACPI_BATTERY_IDLE;
            break;
        case 1:
            value.flow = ACPI_BATTERY_DISCHARGING;
            break;
        case 2:
            value.flow = ACPI_BATTERY_CHARGING;
            break;
        default:
            value.flow = ACPI_BATTERY_FLOW_UNKNOWN;
            break;
        }
    }

    /* Use the same-unit last-full capacity, not design capacity. Preserve
     * disagreement as unknown percentage rather than silently clamping. */
    if (value.last_full.known && value.remaining.known &&
        value.last_full.value != 0 &&
        value.remaining.value <= value.last_full.value) {
        value.percent = (uint8_t)((uint64_t)value.remaining.value * 100U /
            value.last_full.value);
        value.percent_known = true;
    }
    return value;
}

struct acpi_battery_duration
acpi_battery_nominal_discharge(const struct acpi_battery_metadata *battery)
{
    struct acpi_battery_duration value = { false, 0 };

    /* Independent, same-snapshot capacity/rate ratio for a discharging
     * rechargeable battery; ACPI 6.5 section 3.9.3. Never extrapolate when
     * the measured direction, rate, capacity or units are unavailable. */
    if (!battery || battery->flow != ACPI_BATTERY_DISCHARGING ||
        (battery->unit != ACPI_BATTERY_MWH_MW &&
         battery->unit != ACPI_BATTERY_MAH_MA) ||
        !battery->remaining.known || !battery->present_rate.known ||
        battery->present_rate.value == 0)
        return value;

    value.seconds = (uint64_t)battery->remaining.value * UINT64_C(3600) /
        battery->present_rate.value;
    value.known = true;
    return value;
}

struct acpi_battery_duration
acpi_battery_nominal_charge(const struct acpi_battery_metadata *battery)
{
    struct acpi_battery_duration value = { false, 0 };
    uint64_t remaining_to_last_full;

    /* Independent local projection to the historical last-full capacity.
     * Same-unit observations and a positive, charging rate are required.
     * This is not a firmware charging target or a charge-control decision. */
    if (!battery || battery->flow != ACPI_BATTERY_CHARGING ||
        (battery->unit != ACPI_BATTERY_MWH_MW &&
         battery->unit != ACPI_BATTERY_MAH_MA) ||
        !battery->last_full.known || !battery->remaining.known ||
        !battery->present_rate.known || battery->present_rate.value == 0 ||
        battery->last_full.value == 0 ||
        battery->remaining.value > battery->last_full.value)
        return value;

    remaining_to_last_full = (uint64_t)battery->last_full.value -
        battery->remaining.value;
    value.seconds = remaining_to_last_full * UINT64_C(3600) /
        battery->present_rate.value;
    value.known = true;
    return value;
}

struct acpi_battery_capacity_ratio
acpi_battery_last_full_design_ratio(const struct acpi_battery_metadata *battery,
    enum acpi_battery_unit design_unit, uint32_t design_raw)
{
    struct acpi_battery_capacity_ratio ratio = { false, 0 };
    struct acpi_battery_value design;

    if (!battery || (design_unit != ACPI_BATTERY_MWH_MW &&
        design_unit != ACPI_BATTERY_MAH_MA) || battery->unit != design_unit ||
        !battery->last_full.known)
        return ratio;
    design = battery_value(design_raw, true);
    if (!design.known || design.value == 0)
        return ratio;
    ratio.percent = (uint64_t)battery->last_full.value * UINT64_C(100) /
        design.value;
    ratio.known = true;
    return ratio;
}

struct acpi_battery_power_magnitude
acpi_battery_present_power(const struct acpi_battery_metadata *battery)
{
    struct acpi_battery_power_magnitude power = { false, 0 };

    if (!battery || !battery->present_rate.known)
        return power;
    switch (battery->unit) {
    case ACPI_BATTERY_MWH_MW:
        power.microwatts = (uint64_t)battery->present_rate.value * UINT64_C(1000);
        break;
    case ACPI_BATTERY_MAH_MA:
        if (!battery->voltage.known)
            return power;
        power.microwatts = (uint64_t)battery->present_rate.value *
            battery->voltage.value;
        break;
    default:
        return power;
    }
    power.known = true;
    return power;
}

static bool
battery_energy_known(const struct acpi_battery_metadata *battery)
{
    return battery && battery->unit == ACPI_BATTERY_MWH_MW &&
        battery->last_full.known && battery->remaining.known &&
        battery->last_full.value != 0 &&
        battery->remaining.value <= battery->last_full.value;
}

struct acpi_battery_energy_pair
acpi_battery_energy_pair_summary(const struct acpi_battery_metadata *first,
    const struct acpi_battery_metadata *second)
{
    struct acpi_battery_energy_pair value = { false, 0, 0, 0 };

    if (first == second || !battery_energy_known(first) ||
        !battery_energy_known(second))
        return value;
    value.last_full_mwh = (uint64_t)first->last_full.value +
        second->last_full.value;
    value.remaining_mwh = (uint64_t)first->remaining.value +
        second->remaining.value;
    /* Weighted energy total, not the mean of individual percentages.
     * Two uint32_t values and multiplication by 100 fit uint64_t. */
    value.percent = (uint8_t)(value.remaining_mwh * UINT64_C(100) /
        value.last_full_mwh);
    value.known = true;
    return value;
}

static bool
battery_discharge_rate_known(const struct acpi_battery_metadata *battery)
{
    return battery && battery->unit == ACPI_BATTERY_MWH_MW &&
        battery->flow == ACPI_BATTERY_DISCHARGING &&
        battery->present_rate.known && battery->present_rate.value != 0;
}

struct acpi_battery_pair_rate
acpi_battery_discharge_pair_rate(const struct acpi_battery_metadata *first,
    const struct acpi_battery_metadata *second)
{
    struct acpi_battery_pair_rate rate = { false, 0 };

    if (first == second || !battery_discharge_rate_known(first) ||
        !battery_discharge_rate_known(second))
        return rate;
    rate.milliwatts = (uint64_t)first->present_rate.value +
        second->present_rate.value;
    rate.known = true;
    return rate;
}

struct acpi_battery_duration
acpi_battery_nominal_pair_discharge(const struct acpi_battery_metadata *first,
    const struct acpi_battery_metadata *second)
{
    struct acpi_battery_duration value = { false, 0 };
    struct acpi_battery_pair_rate rate =
        acpi_battery_discharge_pair_rate(first, second);

    if (!rate.known || !first->remaining.known || !second->remaining.known)
        return value;
    /* Two uint32_t capacities converted to seconds fit in uint64_t. */
    value.seconds = ((uint64_t)first->remaining.value +
        second->remaining.value) * UINT64_C(3600) / rate.milliwatts;
    value.known = true;
    return value;
}
