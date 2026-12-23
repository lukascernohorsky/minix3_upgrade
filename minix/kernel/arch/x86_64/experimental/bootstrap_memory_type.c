#include "bootstrap_memory_type.h"

const char *
amd64_efi_memory_type_name(uint32_t type)
{
    static const char *const names[] = {
        "reserved",
        "loader-code",
        "loader-data",
        "boot-services-code",
        "boot-services-data",
        "runtime-services-code",
        "runtime-services-data",
        "conventional",
        "unusable",
        "acpi-reclaim",
        "acpi-nvs",
        "memory-mapped-io",
        "memory-mapped-io-port-space",
        "pal-code",
        "persistent"
    };
    if (type >= sizeof(names) / sizeof(names[0]))
        return "unknown";
    return names[type];
}
