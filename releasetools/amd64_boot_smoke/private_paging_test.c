/* Host only: build/walk the exact test tables without activating them. */
#include "private_paging.h"
#include "paging_budget.h"
#include <assert.h>
#include <stdio.h>

_Alignas(4096) static uint64_t region[(SMOKE_DATA_PAGES + 3) * AMD64_BOOTSTRAP_ENTRIES_PER_TABLE];

int
main(void)
{
    uint64_t code = (uintptr_t)region;
    uint64_t data = code + 2 * SMOKE_PAGE_SIZE;
    struct amd64_bootstrap_owned_layout layout;
    assert(amd64_bootstrap_owned_layout(code, data, &layout) == 0);
    assert(layout.map_base == data + SMOKE_PAGE_SIZE);
    assert(layout.stack_base == data + 17 * SMOKE_PAGE_SIZE);
    assert(layout.cpu_base == data + 21 * SMOKE_PAGE_SIZE);
    assert(layout.table_base == data + 23 * SMOKE_PAGE_SIZE);
    assert(layout.data_end == data + 55 * SMOKE_PAGE_SIZE);
    struct smoke_tables tables = {
        (uint64_t *)(uintptr_t)(data + (1 + SMOKE_MAP_PAGES + SMOKE_STACK_PAGES + SMOKE_CPU_TABLE_PAGES) * SMOKE_PAGE_SIZE), 0
    };
    assert(smoke_build_tables(&tables, code, data, SMOKE_CPU_LEGACY_RO) == 0);
    assert(tables.used <= SMOKE_TABLE_PAGES);
    assert(tables.used == amd64_paging_table_budget(code, data,
        data + SMOKE_DATA_PAGES * SMOKE_PAGE_SIZE));
    assert(smoke_leaf(&tables, code) == (code | AMD64_BOOTSTRAP_PTE_PRESENT));
    assert(smoke_leaf(&tables, code + SMOKE_PAGE_SIZE) == 0);
    for (uint64_t page = 0; page < SMOKE_DATA_PAGES; ++page) {
        uint64_t address = data + page * SMOKE_PAGE_SIZE;
        uint64_t expected = address | AMD64_BOOTSTRAP_PTE_PRESENT | AMD64_BOOTSTRAP_PTE_NX;
        if (page >= 1 + SMOKE_MAP_PAGES && page < 1 + SMOKE_MAP_PAGES + SMOKE_STACK_PAGES)
            expected |= AMD64_BOOTSTRAP_PTE_WRITE;
        assert(smoke_leaf(&tables, address) == expected);
    }
    assert(smoke_leaf(&tables, data + SMOKE_DATA_PAGES * SMOKE_PAGE_SIZE) == 0);
    assert(smoke_build_tables(&tables, data, data, SMOKE_CPU_LEGACY_RO) != 0);
    assert(smoke_build_tables(&tables, code + 1, data, SMOKE_CPU_LEGACY_RO) != 0);
    puts("PASS: fixed private table coverage and permissions (host fixture, no CR3 switch)");
    size_t original_used = tables.used;
    assert(smoke_build_tables(&tables, code, data, SMOKE_CPU_NATIVE_TSS_RW) == 0);
    assert(tables.used == original_used);
    assert(smoke_leaf(&tables, code) == (code | AMD64_BOOTSTRAP_PTE_PRESENT));
    assert(smoke_leaf(&tables, code + SMOKE_PAGE_SIZE) == 0);
    for (uint64_t page = 0; page < SMOKE_DATA_PAGES; ++page) {
        uint64_t address = data + page * SMOKE_PAGE_SIZE;
        uint64_t expected = address | AMD64_BOOTSTRAP_PTE_PRESENT | AMD64_BOOTSTRAP_PTE_NX;
        if ((address >= layout.stack_base && address < layout.cpu_base) ||
            address == layout.cpu_base)
            expected |= AMD64_BOOTSTRAP_PTE_WRITE;
        assert(smoke_leaf(&tables, address) == expected);
    }
    assert(smoke_leaf(&tables, data + SMOKE_DATA_PAGES * SMOKE_PAGE_SIZE) == 0);
    assert(smoke_build_tables(&tables, code, data, (enum smoke_cpu_permissions)2) != 0);
    puts("PASS: native TSS page alone gains supervisor RW NX; IDT and all other pages retain permissions");
    return 0;
}
