/* Bounded identity tables for the known QEMU test allocation only. */
#include "private_paging.h"
#include "paging_math.h"
#include "paging_budget.h"
#include "paging_entry.h"


static uint64_t *
owned_table(const struct smoke_tables *tables, uint64_t entry)
{
    uint64_t address = amd64_bootstrap_entry_frame(entry);
    uint64_t base = (uintptr_t)tables->base;
    if (!(entry & AMD64_BOOTSTRAP_PTE_PRESENT) || address < base ||
        address - base >= tables->used * SMOKE_PAGE_SIZE)
        return NULL;
    return (uint64_t *)(uintptr_t)address;
}

static int
add_page(struct smoke_tables *tables, uint64_t address, enum amd64_bootstrap_leaf_access access)
{
    uint64_t *table = tables->base;
    for (unsigned level = AMD64_PAGING_LEVELS; level > 1; --level) {
        uint64_t *slot = &table[amd64_paging_index(address, level)];
        if (*slot == 0) {
            if (tables->used == SMOKE_TABLE_PAGES)
                return -1;
            uint64_t *next = tables->base + tables->used * AMD64_BOOTSTRAP_ENTRIES_PER_TABLE;
            *slot = amd64_bootstrap_table_entry((uintptr_t)next);
            if (!*slot)
                return -1;
            ++tables->used;
        }
        table = owned_table(tables, *slot);
        if (!table)
            return -1;
    }
    uint64_t *slot = &table[amd64_paging_index(address, 1)];
    if (*slot != 0)
        return -1;
    *slot = amd64_bootstrap_leaf_entry(address, access);
    return *slot ? 0 : -1;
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
    if (add_page(tables, code, AMD64_BOOTSTRAP_LEAF_RX) != 0)
        return -1;
    for (uint64_t address = data; address < layout.data_end; address += SMOKE_PAGE_SIZE) {
        enum amd64_bootstrap_leaf_access access = AMD64_BOOTSTRAP_LEAF_RO_NX;
        if (address >= layout.stack_base &&
            address < layout.cpu_base)
            access = AMD64_BOOTSTRAP_LEAF_RW_NX;
        if (add_page(tables, address, access) != 0)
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
