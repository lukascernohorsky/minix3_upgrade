#ifndef MINIX_ACPI_POWER_STATUS_METADATA_H
#define MINIX_ACPI_POWER_STATUS_METADATA_H

#include <stdbool.h>
#include <stdint.h>

enum acpi_adapter_status {
    ACPI_ADAPTER_UNKNOWN,
    ACPI_ADAPTER_OFFLINE,
    ACPI_ADAPTER_ONLINE
};

enum acpi_lid_status {
    ACPI_LID_UNKNOWN,
    ACPI_LID_CLOSED,
    ACPI_LID_OPEN
};

/* An independently supplied scalar with separately established availability.
 * Raw zero is meaningful only if available; these are not AML objects. */
struct acpi_status_observation {
    bool available;
    uint64_t value;
};

struct acpi_power_status_metadata {
    enum acpi_adapter_status adapter;
    enum acpi_lid_status lid;
};

struct acpi_power_status_metadata acpi_power_status_normalize(
    struct acpi_status_observation adapter,
    struct acpi_status_observation lid);

#endif
