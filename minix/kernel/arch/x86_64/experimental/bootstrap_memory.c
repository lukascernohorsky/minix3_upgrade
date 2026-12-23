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
    struct amd64_bootstrap_inventory summary = {0, 0, 0};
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
        ++summary.descriptor_count;
        code_owned |= contains(&d, AMD64_EFI_LOADER_CODE, code, code_bytes);
        data_owned |= contains(&d, AMD64_EFI_LOADER_DATA, data, data_bytes);
        if (d.type != AMD64_EFI_CONVENTIONAL_MEMORY)
            continue;
        if (!d.pages || (d.physical_start & (AMD64_BOOTSTRAP_PAGE_SIZE - 1)) ||
            d.pages > (UINT64_MAX - d.physical_start) / AMD64_BOOTSTRAP_PAGE_SIZE ||
            d.pages > UINT64_MAX - summary.conventional_pages)
            return -1;
        ++summary.conventional_count;
        summary.conventional_pages += d.pages;
    }
    if (!code_owned || !data_owned)
        return -1;
    *result = summary;
    return 0;
}
