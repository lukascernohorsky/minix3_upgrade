/* Bounded identity tables for the known QEMU test allocation only. */
#include "private_paging.h"
#include "paging_math.h"
#include "paging_budget.h"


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
    for (unsigned level = AMD64_PAGING_LEVELS; level > 1; --level) {
        uint64_t *slot = &table[amd64_paging_index(address, level)];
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
    uint64_t *slot = &table[amd64_paging_index(address, 1)];
    if (*slot != 0)
        return -1;
    *slot = address | flags | AMD64_BOOTSTRAP_PTE_PRESENT;
    return 0;
}

int
smoke_build_tables(struct smoke_tables *tables, uint64_t code, uint64_t data)
{
    struct amd64_bootstrap_owned_layout layout;
    if (!tables || amd64_bootstrap_owned_layout(code, data, &layout) != 0 ||
        (uintptr_t)tables->base != layout.table_base)
        return -1;
    const uint32_t budget = amd64_paging_table_budget(code, data, layout.data_end);
    if (!budget || budget > SMOKE_TABLE_PAGES)
        return -1;
    for (size_t i = 0; i < SMOKE_TABLE_PAGES * AMD64_BOOTSTRAP_ENTRIES_PER_TABLE; ++i)
        tables->base[i] = 0;
    tables->used = 1;
    if (add_page(tables, code, 0) != 0)
        return -1;
    for (uint64_t address = data; address < layout.data_end; address += SMOKE_PAGE_SIZE) {
        uint64_t flags = AMD64_BOOTSTRAP_PTE_NX;
        if (address >= layout.stack_base &&
            address < layout.cpu_base)
            flags |= AMD64_BOOTSTRAP_PTE_WRITE;
        if (add_page(tables, address, flags) != 0)
            return -1;
    }
    return tables->used == budget ? 0 : -1;
}

uint64_t
smoke_leaf(const struct smoke_tables *tables, uint64_t address)
{
    if (!tables || tables->used == 0 || tables->used > SMOKE_TABLE_PAGES ||
        !amd64_paging_low_page_range(address, SMOKE_PAGE_SIZE))
        return 0;
    uint64_t *table = tables->base;
    for (unsigned level = AMD64_PAGING_LEVELS; level > 1; --level) {
        table = owned_table(tables, table[amd64_paging_index(address, level)]);
        if (!table)
            return 0;
    }
    return table[amd64_paging_index(address, 1)];
}
