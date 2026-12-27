/* Host-only proof that exactly two explicit leaves have U/S permission. */
#include "private_paging.h"
#include "paging_math.h"
#include "paging_entry.h"
#include "paging_budget.h"
#include <assert.h>
#include <stdio.h>
_Alignas(4096) static uint64_t region[(SMOKE_DATA_PAGES + 4) * AMD64_BOOTSTRAP_ENTRIES_PER_TABLE];

static int
effective_user(const struct smoke_tables *tables, uint64_t address)
{
    const uint64_t *table = tables->base;
    for (unsigned level = AMD64_PAGING_LEVELS; level > 0; --level) {
        uint64_t entry = table[amd64_paging_index(address, level)];
        if ((entry & (AMD64_BOOTSTRAP_PTE_PRESENT | AMD64_BOOTSTRAP_PTE_USER)) !=
            (AMD64_BOOTSTRAP_PTE_PRESENT | AMD64_BOOTSTRAP_PTE_USER))
            return 0;
        if (level > 1)
            table = (const uint64_t *)(uintptr_t)amd64_bootstrap_entry_frame(entry);
    }
    return 1;
}

int
main(void)
{
    /* Across a 2 MiB boundary, 1 GiB and 512 GiB, the second code page
     * requires 1, 2 and 3 additional prefixes respectively. */
    const uint64_t apart = UINT64_C(0x10000000000);
    for (unsigned shift = 21; shift <= 39; shift += 9) {
        uint64_t boundary = UINT64_C(1) << shift;
        uint32_t before = amd64_paging_table_budget(boundary - 2 * SMOKE_PAGE_SIZE, apart, apart + SMOKE_PAGE_SIZE);
        uint32_t across = amd64_paging_table_budget(boundary - SMOKE_PAGE_SIZE, apart, apart + SMOKE_PAGE_SIZE);
        assert(across == before + (shift - 21) / 9 + 1);
    }
    assert(!amd64_paging_table_budget(AMD64_BOOTSTRAP_LOW_END - SMOKE_PAGE_SIZE, apart, apart + SMOKE_PAGE_SIZE));
    uint64_t code = (uintptr_t)region;
    uint64_t data = code + 3 * SMOKE_PAGE_SIZE;
    struct amd64_bootstrap_owned_layout layout;
    assert(amd64_bootstrap_owned_layout(code, data, &layout) == 0);
    uint64_t user_code = layout.data_end - 3 * SMOKE_PAGE_SIZE;
    uint64_t user_stack = layout.data_end - 2 * SMOKE_PAGE_SIZE;
    uint64_t irq_stack = layout.data_end - SMOKE_PAGE_SIZE;
    assert(user_code == layout.table_base + SMOKE_TABLE_PAGES * SMOKE_PAGE_SIZE);
    struct smoke_tables tables = { (void *)(uintptr_t)layout.table_base, 0 };
    assert(smoke_build_tables(&tables, code, data, SMOKE_CPU_NATIVE_TSS_RW) == 0);
    assert(smoke_leaf(&tables, code) == (code | AMD64_BOOTSTRAP_PTE_PRESENT));
    assert(!effective_user(&tables, code));
    for (uint64_t address = data; address < layout.data_end; address += SMOKE_PAGE_SIZE) {
        uint64_t expected = address | AMD64_BOOTSTRAP_PTE_PRESENT | AMD64_BOOTSTRAP_PTE_NX;
        if ((address >= layout.stack_base && address < layout.cpu_base) ||
            address == layout.cpu_base || address == irq_stack)
            expected |= AMD64_BOOTSTRAP_PTE_WRITE;
        if (address == user_code)
            expected = address | AMD64_BOOTSTRAP_PTE_PRESENT | AMD64_BOOTSTRAP_PTE_USER;
        if (address == user_stack)
            expected |= AMD64_BOOTSTRAP_PTE_WRITE | AMD64_BOOTSTRAP_PTE_USER;
        assert(smoke_leaf(&tables, address) == expected);
        assert(effective_user(&tables, address) == (address == user_code || address == user_stack));
    }
    assert(!smoke_leaf(&tables, layout.data_end));
    assert(!effective_user(&tables, layout.data_end));
    assert(smoke_leaf(&tables, code + SMOKE_PAGE_SIZE) == ((code + SMOKE_PAGE_SIZE) | AMD64_BOOTSTRAP_PTE_PRESENT));
    assert(!effective_user(&tables, code + SMOKE_PAGE_SIZE));
    assert(!smoke_leaf(&tables, code + 2 * SMOKE_PAGE_SIZE));
    /* Negative control: clearing the user bit at the root must revoke the
     * effective permission even with unchanged user leaf bits. */
    uint64_t *root = &tables.base[amd64_paging_index(user_code, AMD64_PAGING_LEVELS)];
    *root &= ~AMD64_BOOTSTRAP_PTE_USER;
    assert(smoke_leaf(&tables, user_code) & AMD64_BOOTSTRAP_PTE_USER);
    assert(!effective_user(&tables, user_code));
    puts("PASS: private CPL3 mappings are exactly user RX and user RW NX, dedicated supervisor IRQ stack, negative ancestor control");
    return 0;
}
