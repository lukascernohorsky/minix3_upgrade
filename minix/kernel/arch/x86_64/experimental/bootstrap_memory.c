#include "bootstrap_memory.h"
#include <stddef.h>

static int
contains(const struct amd64_efi_memory_descriptor *d, uint32_t type,
    uint64_t base, uint64_t bytes)
{
    uint64_t span, offset;
    if (d->type != type || d->pages > UINT64_MAX / AMD64_BOOTSTRAP_PAGE_SIZE ||
        base < d->physical_start)
        return 0;
    span = d->pages * AMD64_BOOTSTRAP_PAGE_SIZE;
    offset = base - d->physical_start;
    return offset <= span && bytes <= span - offset;
}

int
amd64_bootstrap_inventory(const void *map, uint64_t map_bytes,
    uint64_t stride, uint64_t code, uint64_t code_bytes,
    uint64_t data, uint64_t data_bytes, struct amd64_bootstrap_inventory *result)
{
    uint64_t descriptor_count = 0, conventional_count = 0, conventional_pages = 0;
    size_t nr = 0;
    size_t acpi_nr = 0;
    struct amd64_bootstrap_acpi_region acpi[AMD64_BOOTSTRAP_MAX_ACPI_REGIONS];
    struct amd64_bootstrap_region regions[AMD64_BOOTSTRAP_MAX_CONVENTIONAL_REGIONS];
    int code_owned = 0, data_owned = 0;
    if (!map || !result || !map_bytes || map_bytes > AMD64_BOOTSTRAP_MAX_MAP_BYTES ||
        stride < sizeof(struct amd64_efi_memory_descriptor) || stride % 8 != 0 ||
        map_bytes % stride != 0 || !code_bytes || !data_bytes ||
        code > UINT64_MAX - code_bytes || data > UINT64_MAX - data_bytes ||
        (code < data + data_bytes && data < code + code_bytes))
        return -1;

    const unsigned char *src = map;
    for (uint64_t off = 0; off < map_bytes; off += stride) {
        struct amd64_efi_memory_descriptor d;
        unsigned char *dst = (void *)&d;
        for (size_t i = 0; i < sizeof(d); ++i)
            dst[i] = src[off + i];
        ++descriptor_count;
        code_owned |= contains(&d, AMD64_EFI_LOADER_CODE, code, code_bytes);
        data_owned |= contains(&d, AMD64_EFI_LOADER_DATA, data, data_bytes);
        if (d.type == AMD64_EFI_ACPI_RECLAIM_MEMORY ||
            d.type == AMD64_EFI_ACPI_MEMORY_NVS) {
            if (!d.pages || (d.physical_start & (AMD64_BOOTSTRAP_PAGE_SIZE - 1)) ||
                d.pages > (UINT64_MAX - d.physical_start) / AMD64_BOOTSTRAP_PAGE_SIZE ||
                acpi_nr == AMD64_BOOTSTRAP_MAX_ACPI_REGIONS)
                return -1;
            const uint64_t end = d.physical_start + d.pages * AMD64_BOOTSTRAP_PAGE_SIZE;
            if ((d.physical_start < code + code_bytes && code < end) ||
                (d.physical_start < data + data_bytes && data < end))
                return -1;
            size_t pos = acpi_nr++;
            while (pos && acpi[pos - 1].base > d.physical_start) {
                acpi[pos] = acpi[pos - 1];
                --pos;
            }
            acpi[pos] = (struct amd64_bootstrap_acpi_region){
                d.physical_start, end, d.attributes, d.type};
            continue;
        }
        if (d.type != AMD64_EFI_CONVENTIONAL_MEMORY)
            continue;
        if (!d.pages || (d.physical_start & (AMD64_BOOTSTRAP_PAGE_SIZE - 1)) ||
            d.pages > (UINT64_MAX - d.physical_start) / AMD64_BOOTSTRAP_PAGE_SIZE ||
            d.pages > UINT64_MAX - conventional_pages)
            return -1;
        ++conventional_count;
        conventional_pages += d.pages;
        if (nr == AMD64_BOOTSTRAP_MAX_CONVENTIONAL_REGIONS)
            return -1;
        const uint64_t end = d.physical_start + d.pages * AMD64_BOOTSTRAP_PAGE_SIZE;
        if ((d.physical_start < code + code_bytes && code < end) ||
            (d.physical_start < data + data_bytes && data < end))
            return -1;
        /* Insert the descriptor range in physical-address order. */
        size_t pos = nr++;
        while (pos > 0 && regions[pos - 1].base > d.physical_start) {
            regions[pos] = regions[pos - 1];
            --pos;
        }
        regions[pos].base = d.physical_start;
        regions[pos].end = end;
        regions[pos].attributes = d.attributes;
    }
    if (!code_owned || !data_owned)
        return -1;
    /* Reject overlapping conventional metadata and merge adjacent regions.
     * This is only an inventory; no pages are obtained or mapped. */
    size_t merged = 0;
    for (size_t i = 0; i < nr; ++i) {
        if (!merged || regions[merged - 1].end < regions[i].base ||
            (regions[merged - 1].end == regions[i].base &&
             regions[merged - 1].attributes != regions[i].attributes)) {
            regions[merged++] = regions[i];
        } else if (regions[merged - 1].end == regions[i].base) {
            regions[merged - 1].end = regions[i].end;
        } else {
            return -1;
        }
    }
    uint64_t pages = 0;
    for (size_t i = 0; i < merged; ++i)
        pages += (regions[i].end - regions[i].base) / AMD64_BOOTSTRAP_PAGE_SIZE;
    if (pages != conventional_pages)
        return -1;
    /* Validate the metadata before publishing either inventory. */
    for (size_t i = 0; i < acpi_nr; ++i) {
        if (i && acpi[i - 1].end > acpi[i].base)
            return -1;
        for (size_t j = 0; j < merged; ++j)
            if (acpi[i].base < regions[j].end && regions[j].base < acpi[i].end)
                return -1;
    }
    result->descriptor_count = descriptor_count;
    result->conventional_count = conventional_count;
    result->conventional_pages = conventional_pages;
    result->region_count = merged;
    for (size_t i = 0; i < merged; ++i)
        result->regions[i] = regions[i];
    result->acpi_region_count = acpi_nr;
    for (size_t i = 0; i < AMD64_BOOTSTRAP_MAX_ACPI_REGIONS; ++i)
        result->acpi_regions[i] = i < acpi_nr ? acpi[i] :
            (struct amd64_bootstrap_acpi_region){0, 0, 0, 0};
    return 0;
}
