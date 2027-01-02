#include "include/boot_memory.h"

/* EFI_MEMORY_WP, RP, RO and RUNTIME cannot describe ordinary writable RAM.
 * XP alone is acceptable for physical allocator data; virtual execute
 * permission is a separate policy. No runtime/loader regions are reclaimed. */
#define BOOT_EXCLUDED_ATTR (UINT64_C(0x1000) | UINT64_C(0x2000) | \
    UINT64_C(0x20000) | (UINT64_C(1) << 63))
#define PAGE MINIX_AMD64_BOOT_PAGE_SIZE
#define LIMIT MINIX_AMD64_BOOT_ALLOC_LIMIT
#define RES_CAP (1 + AMD64_BOOT_MAX_RESERVED + MINIX_AMD64_MAX_MODULES)

static int
insert_reservation(struct amd64_boot_reservation *r, size_t *n,
    uint64_t base, uint64_t end, uint64_t limit)
{
    size_t pos;
    if (base >= end || end > limit || *n >= RES_CAP)
        return -1;
    base &= ~(PAGE - 1);
    end = (end + PAGE - 1) & ~(PAGE - 1);
    pos = (*n)++;
    while (pos && r[pos - 1].base > base) {
        r[pos] = r[pos - 1];
        --pos;
    }
    r[pos].base = base;
    r[pos].end = end;
    return 0;
}

static int
append(struct amd64_boot_memory_plan *p, uint64_t base, uint64_t end)
{
    if (base == end)
        return 0;
    if (p->map_count) {
        struct minix_amd64_boot_memory *prev = &p->map[p->map_count - 1];
        if (prev->mm_base_addr + prev->mm_length == base) {
            prev->mm_length += end - base;
            goto accounted;
        }
    }
    if (p->map_count == MINIX_AMD64_BOOT_MAX_RANGES)
        return -1;
    p->map[p->map_count].mm_base_addr = base;
    p->map[p->map_count++].mm_length = end - base;
accounted:
    p->admitted_pages += (end - base) / PAGE;
    p->high_phys = end;
    return 0;
}

int
amd64_boot_memory_plan(const struct amd64_bootstrap_inventory *inventory,
    uint64_t physical_limit, const struct amd64_boot_reservation *reserved,
    size_t reserved_count, const struct minix_amd64_boot_module *modules,
    size_t module_count, size_t kernel_index,
    struct amd64_boot_memory_plan *result)
{
    struct amd64_boot_reservation blocked[RES_CAP];
    struct amd64_boot_memory_plan p = { .map_count = 0 };
    size_t n = 0;
    uint64_t previous_end = 0, total = 0, low = 0;

    if (!inventory || !result || !modules || !module_count ||
        module_count > MINIX_AMD64_MAX_MODULES || kernel_index >= module_count ||
        reserved_count > AMD64_BOOT_MAX_RESERVED ||
        (reserved_count && !reserved) ||
        physical_limit < LIMIT || physical_limit > (UINT64_C(1) << 52) ||
        (physical_limit & (PAGE - 1)) || !inventory->region_count ||
        inventory->region_count > AMD64_BOOTSTRAP_MAX_CONVENTIONAL_REGIONS)
        return -1;
    if (inventory->acpi_region_count > AMD64_BOOTSTRAP_MAX_ACPI_REGIONS)
        return -1;
    for (size_t i = 0; i < inventory->acpi_region_count; ++i) {
        const struct amd64_bootstrap_acpi_region *a = &inventory->acpi_regions[i];
        if (a->base >= a->end || a->end > physical_limit ||
            ((a->base | a->end) & (PAGE - 1)) ||
            (a->type != AMD64_EFI_ACPI_RECLAIM_MEMORY &&
             a->type != AMD64_EFI_ACPI_MEMORY_NVS) ||
            (i && inventory->acpi_regions[i - 1].end > a->base))
            return -1;
        for (size_t j = 0; j < inventory->region_count; ++j)
            if (a->base < inventory->regions[j].end &&
                inventory->regions[j].base < a->end)
                return -1;
        for (size_t j = 0; j < reserved_count; ++j)
            if (a->base < reserved[j].end && reserved[j].base < a->end)
                return -1;
        for (size_t j = 0; j < module_count; ++j)
            if (a->base < modules[j].mod_end && modules[j].mod_start < a->end)
                return -1;
    }
    if (insert_reservation(blocked, &n, 0, PAGE, physical_limit))
        return -1;
    for (size_t i = 0; i < reserved_count; ++i)
        if (insert_reservation(blocked, &n, reserved[i].base,
            reserved[i].end, physical_limit))
            return -1;
    for (size_t i = 0; i < module_count; ++i) {
        const uint64_t base = modules[i].mod_start, end = modules[i].mod_end;
        if (base < PAGE || base >= end || end > LIMIT)
            return -1;
        for (size_t j = 0; j < i; ++j)
            if (base < modules[j].mod_end && modules[j].mod_start < end)
                return -1;
        if (insert_reservation(blocked, &n, base, end, physical_limit))
            return -1;
        p.modules[i] = modules[i];
    }
    p.module_count = module_count;
    p.kernel_index = kernel_index;

    for (uint64_t i = 0; i < inventory->region_count; ++i) {
        const struct amd64_bootstrap_region *r = &inventory->regions[i];
        uint64_t cursor = r->base, end = r->end;
        if (cursor >= end || cursor < previous_end || end > physical_limit ||
            ((cursor | end) & (PAGE - 1)))
            return -1;
        previous_end = end;
        total += (end - cursor) / PAGE;
        if (cursor >= LIMIT)
            continue;
        if (end > LIMIT)
            end = LIMIT;
        low += (end - cursor) / PAGE;
        if (r->attributes & BOOT_EXCLUDED_ATTR)
            continue;
        for (size_t j = 0; j < n && cursor < end; ++j) {
            if (blocked[j].end <= cursor)
                continue;
            if (blocked[j].base >= end)
                break;
            if (blocked[j].base > cursor &&
                append(&p, cursor, blocked[j].base))
                return -1;
            cursor = blocked[j].end;
        }
        if (cursor < end && append(&p, cursor, end))
            return -1;
    }
    if (total != inventory->conventional_pages || !p.map_count)
        return -1;
    p.high_pages = total - low;
    p.withheld_low_pages = low - p.admitted_pages;
    *result = p;
    return 0;
}
