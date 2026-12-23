/* Independent CPU-only MINIX implementation from ACPI 6.5 chapters 9/10
 * scalar return-value definitions. NetBSD 11 acpi_acad.c and acpi_lid.c
 * were reference cross-checks, with original notices reproduced in
 * POWER-STATUS-NOTICES.md. No AML or service/power policy here.
 */
#include "power_status_metadata.h"

struct acpi_power_status_metadata
acpi_power_status_normalize(struct acpi_status_observation adapter,
    struct acpi_status_observation lid)
{
    struct acpi_power_status_metadata value = {
        ACPI_ADAPTER_UNKNOWN, ACPI_LID_UNKNOWN
    };

    /* _PSR has two defined outcomes, not a general integer truth value. */
    if (adapter.available) {
        if (adapter.value == 0)
            value.adapter = ACPI_ADAPTER_OFFLINE;
        else if (adapter.value == 1)
            value.adapter = ACPI_ADAPTER_ONLINE;
    }

    /* _LID differs: a successful nonzero observation describes open. */
    if (lid.available)
        value.lid = lid.value == 0 ? ACPI_LID_CLOSED : ACPI_LID_OPEN;

    return value;
}
