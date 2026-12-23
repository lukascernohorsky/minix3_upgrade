#include "bootstrap_memory_type.h"
#include "bootstrap_memory.h"
#include <assert.h>
#include <stdio.h>
#include <string.h>
#include <efi.h>

_Static_assert(EfiLoaderCode == AMD64_EFI_LOADER_CODE, "loader code");
_Static_assert(EfiLoaderData == AMD64_EFI_LOADER_DATA, "loader data");
_Static_assert(EfiConventionalMemory == AMD64_EFI_CONVENTIONAL_MEMORY,
    "conventional");
_Static_assert(EfiMaxMemoryType == 15, "in-tree EFI type table size");

int
main(void)
{
    struct expected_type {
        EFI_MEMORY_TYPE type;
        const char *label;
    };
    static const struct expected_type expected[] = {
        { EfiReservedMemoryType, "reserved" },
        { EfiLoaderCode, "loader-code" },
        { EfiLoaderData, "loader-data" },
        { EfiBootServicesCode, "boot-services-code" },
        { EfiBootServicesData, "boot-services-data" },
        { EfiRuntimeServicesCode, "runtime-services-code" },
        { EfiRuntimeServicesData, "runtime-services-data" },
        { EfiConventionalMemory, "conventional" },
        { EfiUnusableMemory, "unusable" },
        { EfiACPIReclaimMemory, "acpi-reclaim" },
        { EfiACPIMemoryNVS, "acpi-nvs" },
        { EfiMemoryMappedIO, "memory-mapped-io" },
        { EfiMemoryMappedIOPortSpace, "memory-mapped-io-port-space" },
        { EfiPalCode, "pal-code" },
        { EfiPersistentMemory, "persistent" }
    };
    for (size_t i = 0; i < sizeof(expected) / sizeof(expected[0]); ++i)
        assert(strcmp(amd64_efi_memory_type_name((uint32_t)expected[i].type),
            expected[i].label) == 0);
    assert(strcmp(amd64_efi_memory_type_name((uint32_t)EfiMaxMemoryType),
        "unknown") == 0);
    assert(strcmp(amd64_efi_memory_type_name(UINT32_MAX), "unknown") == 0);
    puts("PASS: firmware memory-type diagnostic names (in-tree EFI enum)");
    return 0;
}
