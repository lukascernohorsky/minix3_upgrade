#include <assert.h>
#include <stdio.h>
#include "power_status_metadata.h"

int
main(void)
{
    struct acpi_status_observation adapter = { true, 1 };
    struct acpi_status_observation lid = { true, 1 };
    struct acpi_power_status_metadata status;

    status = acpi_power_status_normalize(adapter, lid);
    assert(status.adapter == ACPI_ADAPTER_ONLINE && status.lid == ACPI_LID_OPEN);

    lid.value = 0;
    status = acpi_power_status_normalize(adapter, lid);
    assert(status.adapter == ACPI_ADAPTER_ONLINE && status.lid == ACPI_LID_CLOSED);

    adapter.value = 0;
    lid.value = 1;
    status = acpi_power_status_normalize(adapter, lid);
    assert(status.adapter == ACPI_ADAPTER_OFFLINE && status.lid == ACPI_LID_OPEN);

    /* Each observation can be independently unavailable. */
    adapter.available = false;
    status = acpi_power_status_normalize(adapter, lid);
    assert(status.adapter == ACPI_ADAPTER_UNKNOWN && status.lid == ACPI_LID_OPEN);

    adapter.available = true;
    adapter.value = 0;
    lid.available = false;
    status = acpi_power_status_normalize(adapter, lid);
    assert(status.adapter == ACPI_ADAPTER_OFFLINE && status.lid == ACPI_LID_UNKNOWN);

    adapter.available = false;
    lid.value = 0;
    status = acpi_power_status_normalize(adapter, lid);
    assert(status.adapter == ACPI_ADAPTER_UNKNOWN && status.lid == ACPI_LID_UNKNOWN);

    /* _LID accepts a reported nonzero value rather than only 1. */
    adapter.available = true;
    adapter.value = 1;
    lid.available = true;
    lid.value = 2;
    status = acpi_power_status_normalize(adapter, lid);
    assert(status.adapter == ACPI_ADAPTER_ONLINE && status.lid == ACPI_LID_OPEN);


    /* Adapter scalar 2 is not defined; unlike lid, nonzero is not enough. */
    adapter.value = 2;
    status = acpi_power_status_normalize(adapter, lid);
    assert(status.adapter == ACPI_ADAPTER_UNKNOWN && status.lid == ACPI_LID_OPEN);
    puts("ACPI adapter and lid independent scalar status metadata passed");
    return 0;
}
