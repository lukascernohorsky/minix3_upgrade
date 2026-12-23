/* Bounded identity tables for the known QEMU test allocation only. */
#include "private_paging.h"

static int
valid_range(uint64_t base, uint64_t bytes)
{
    return base != 0 && (base & (SMOKE_PAGE_SIZE - 1)) == 0 &&
        base < AMD64_BOOTSTRAP_LOW_END && bytes <= AMD64_BOOTSTRAP_LOW_END - base;
}

static uint64_t *
owned_table(const struct smoke_tables *tables, uint64_t entry)
{
    uint64_t address = entry & AMD64_BOOTSTRAP_PTE_ADDR;
    uint64_t base = (uintptr_t)tables->base;
    if (!(entry & AMD64_BOOTSTRAP_PTE_PRESENT) || address < base ||
        address - base >= tables->used * SMOKE_PAGE_SIZE)
        return NULL;
    return (uint64_t *)(uintptr_t)address;
}

static int
add_page(struct smoke_tables *tables, uint64_t address, uint64_t flags)
{
    uint64_t *table = tables->base;
    for (unsigned int shift = 39; shift >= 21; shift -= 9) {
        uint64_t *slot = &table[(address >> shift) & 511u];
        if (*slot == 0) {
            if (tables->used == SMOKE_TABLE_PAGES)
                return -1;
            uint64_t *next = tables->base + tables->used++ * AMD64_BOOTSTRAP_ENTRIES_PER_TABLE;
            *slot = (uintptr_t)next | AMD64_BOOTSTRAP_PTE_PRESENT | AMD64_BOOTSTRAP_PTE_WRITE;
        }
        table = owned_table(tables, *slot);
        if (!table)
            return -1;
    }
    uint64_t *slot = &table[(address >> 12) & 511u];
    if (*slot != 0)
        return -1;
    *slot = address | flags | AMD64_BOOTSTRAP_PTE_PRESENT;
    return 0;
}

int
smoke_build_tables(struct smoke_tables *tables, uint64_t code, uint64_t data)
{
    const uint64_t data_bytes = SMOKE_DATA_PAGES * SMOKE_PAGE_SIZE;
    const uint64_t stack_first = 1 + SMOKE_MAP_PAGES;
    const uint64_t stack_end = stack_first + SMOKE_STACK_PAGES;
    const uint64_t table_first = stack_end + SMOKE_CPU_TABLE_PAGES;
    if (!tables || !valid_range(code, SMOKE_PAGE_SIZE) ||
        !valid_range(data, data_bytes) ||
        (code < data + data_bytes && data < code + SMOKE_PAGE_SIZE) ||
        (uintptr_t)tables->base != data + table_first * SMOKE_PAGE_SIZE)
        return -1;
    for (size_t i = 0; i < SMOKE_TABLE_PAGES * AMD64_BOOTSTRAP_ENTRIES_PER_TABLE; ++i)
        tables->base[i] = 0;
    tables->used = 1;
    if (add_page(tables, code, 0) != 0)
        return -1;
    for (uint64_t page = 0; page < SMOKE_DATA_PAGES; ++page) {
        uint64_t flags = AMD64_BOOTSTRAP_PTE_NX;
        if (page >= stack_first && page < stack_end)
            flags |= AMD64_BOOTSTRAP_PTE_WRITE;
        if (add_page(tables, data + page * SMOKE_PAGE_SIZE, flags) != 0)
            return -1;
    }
    return 0;
}

uint64_t
smoke_leaf(const struct smoke_tables *tables, uint64_t address)
{
    if (!tables || tables->used == 0 || tables->used > SMOKE_TABLE_PAGES ||
        !valid_range(address, SMOKE_PAGE_SIZE))
        return 0;
    uint64_t *table = tables->base;
    for (unsigned int shift = 39; shift >= 21; shift -= 9) {
        table = owned_table(tables, table[(address >> shift) & 511u]);
        if (!table)
            return 0;
    }
    return table[(address >> 12) & 511u];
}
