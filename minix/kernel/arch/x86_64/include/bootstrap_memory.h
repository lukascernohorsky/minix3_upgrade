#ifndef MINIX_AMD64_BOOTSTRAP_MEMORY_H
#define MINIX_AMD64_BOOTSTRAP_MEMORY_H

#include <stdint.h>
#include "bootstrap_paging.h"

#define AMD64_EFI_LOADER_CODE 1u
#define AMD64_EFI_LOADER_DATA 2u
#define AMD64_EFI_CONVENTIONAL_MEMORY 7u
#define AMD64_EFI_ACPI_RECLAIM_MEMORY 9u
#define AMD64_EFI_ACPI_MEMORY_NVS 10u
#define AMD64_BOOTSTRAP_MAX_MAP_BYTES UINT64_C(65536)
#define AMD64_BOOTSTRAP_MAX_CONVENTIONAL_REGIONS 64u
#define AMD64_BOOTSTRAP_MAX_ACPI_REGIONS 64u

/* Standard native firmware descriptor prefix; the actual stride may be
 * larger. This is independent of the experimental handoff structure. */
struct amd64_efi_memory_descriptor {
    uint32_t type;
    uint32_t pad;
    uint64_t physical_start;
    uint64_t virtual_start;
    uint64_t pages;
    uint64_t attributes;
};
_Static_assert(sizeof(struct amd64_efi_memory_descriptor) == 40, "EFI descriptor prefix");

/* Half-open physical range; metadata only, never dereferenced here. */
struct amd64_bootstrap_region {
    uint64_t base;
    uint64_t end;
    uint64_t attributes;
};

/* Typed firmware-owned intervals; excluded from allocation and mapping. */
struct amd64_bootstrap_acpi_region {
    uint64_t base, end, attributes;
    uint64_t type;
};

struct amd64_bootstrap_inventory {
    uint64_t descriptor_count;
    uint64_t conventional_count;
    uint64_t conventional_pages;
    uint64_t region_count;
    struct amd64_bootstrap_region regions[AMD64_BOOTSTRAP_MAX_CONVENTIONAL_REGIONS];
    uint64_t acpi_region_count;
    struct amd64_bootstrap_acpi_region acpi_regions[AMD64_BOOTSTRAP_MAX_ACPI_REGIONS];
};

/* Read-only inventory of an already owned firmware map. The conventional
 * count is accounting only: the function does not allocate/reclaim/map RAM. */
int amd64_bootstrap_inventory(const void *map, uint64_t map_bytes,
    uint64_t stride, uint64_t code, uint64_t code_bytes,
    uint64_t data, uint64_t data_bytes, struct amd64_bootstrap_inventory *result);
#endif
