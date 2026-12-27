/* Bounded identity tables for the known QEMU test allocation only. */
#include "private_paging.h"
#include "paging_math.h"
#include "paging_budget.h"
#include "paging_entry.h"
#include "bootstrap_owned_leaf.h"
#ifdef MINIX_BOOT_PAIR
#define ROOT_PAGES (SMOKE_TABLE_PAGES / 2)
#else
#define ROOT_PAGES SMOKE_TABLE_PAGES
#endif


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
add_page(struct smoke_tables *tables, uint64_t address, uint64_t leaf)
{
    uint64_t *table = tables->base;
    for (unsigned level = AMD64_PAGING_LEVELS; level > 1; --level) {
        uint64_t *slot = &table[amd64_paging_index(address, level)];
        if (*slot == 0) {
            if (tables->used == ROOT_PAGES)
                return -1;
            uint64_t *next = tables->base + tables->used * AMD64_BOOTSTRAP_ENTRIES_PER_TABLE;
            *slot = amd64_bootstrap_table_entry((uintptr_t)next);
            if (!*slot)
                return -1;
            ++tables->used;
        }
#ifdef MINIX_NATIVE_USER_SMOKE
        /* Parent U/S is required for a user leaf; supervisor leaves remain
         * supervisor-only even in a shared upper-level subtree. */
        if (leaf & AMD64_BOOTSTRAP_PTE_USER)
            *slot |= AMD64_BOOTSTRAP_PTE_USER;
#endif
        table = owned_table(tables, *slot);
        if (!table)
            return -1;
    }
    uint64_t *slot = &table[amd64_paging_index(address, 1)];
    if (*slot != 0)
        return -1;
    *slot = leaf;
    return *slot ? 0 : -1;
}

int
smoke_build_tables(struct smoke_tables *tables, uint64_t code, uint64_t data
#if defined(MINIX_NATIVE_TSS_SMOKE) || defined(SMOKE_PAGING_TEST_BOTH)
    ,
    enum smoke_cpu_permissions cpu_permissions
#endif
)
{
    struct amd64_bootstrap_owned_layout layout;
    if (!tables ||
#if defined(MINIX_NATIVE_TSS_SMOKE) || defined(SMOKE_PAGING_TEST_BOTH)
        (cpu_permissions != SMOKE_CPU_LEGACY_RO &&
        cpu_permissions != SMOKE_CPU_NATIVE_TSS_RW) ||
#endif
        amd64_bootstrap_owned_layout(code, data, &layout) != 0 ||
        ((uintptr_t)tables->base != layout.table_base
#ifdef MINIX_BOOT_PAIR
        && (uintptr_t)tables->base != layout.table_base + ROOT_PAGES * SMOKE_PAGE_SIZE
#endif
        ))
        return -1;
    const uint32_t budget = amd64_paging_table_budget(code, data, layout.data_end);
    if (!budget || budget > ROOT_PAGES)
        return -1;
    for (size_t i = 0; i < ROOT_PAGES * AMD64_BOOTSTRAP_ENTRIES_PER_TABLE; ++i)
        tables->base[i] = 0;
    tables->used = 1;
    /* Verify every constructed leaf through the same bounded walker.
     * add_page rejects overwriting an existing leaf, so later additions
     * cannot replace any previously verified leaf. */
#ifdef MINIX_NATIVE_USER_SMOKE
    for (uint64_t page = 0; page < SMOKE_CODE_PAGES + SMOKE_DATA_PAGES; ++page) {
        uint64_t address = page < SMOKE_CODE_PAGES ? code + page * SMOKE_PAGE_SIZE :
            data + (page - SMOKE_CODE_PAGES) * SMOKE_PAGE_SIZE;
#else
    for (uint64_t page = 0; page <= SMOKE_DATA_PAGES; ++page) {
        uint64_t address = page ? data + (page - 1) * SMOKE_PAGE_SIZE : code;
#endif
        uint64_t expected = amd64_bootstrap_owned_leaf(&layout, code, data, address);
#if defined(MINIX_NATIVE_TSS_SMOKE) || defined(SMOKE_PAGING_TEST_BOTH)
        /* LTR sets the busy bit in the GDT in memory. The native GDT/TSS
         * CPU page alone must be writable and NX, still supervisor-only.
         * IDT, firmware map and page-table pages stay read-only. */
        if (cpu_permissions == SMOKE_CPU_NATIVE_TSS_RW && address == layout.cpu_base)
            expected = amd64_bootstrap_leaf_entry(address, AMD64_BOOTSTRAP_LEAF_RW_NX);
#endif
#ifdef MINIX_NATIVE_USER_SMOKE
#ifdef MINIX_BOOT_PAIR
        uint64_t own = layout.data_end -
            ((uintptr_t)tables->base == layout.table_base ? 6 : 4)*SMOKE_PAGE_SIZE;
        if (address == own)
            expected = amd64_bootstrap_leaf_entry(address, AMD64_BOOTSTRAP_LEAF_RX) |
                AMD64_BOOTSTRAP_PTE_USER;
        else if (address == own + SMOKE_PAGE_SIZE)
            expected = amd64_bootstrap_leaf_entry(address, AMD64_BOOTSTRAP_LEAF_RW_NX) |
                AMD64_BOOTSTRAP_PTE_USER;
        else if (address >= layout.data_end-2*SMOKE_PAGE_SIZE && address < layout.data_end)
            expected = amd64_bootstrap_leaf_entry(address, AMD64_BOOTSTRAP_LEAF_RW_NX);
#else
        /* Three distinct extra pages, not page-table storage. */
        if (address == layout.data_end - 3 * SMOKE_PAGE_SIZE)
            expected = amd64_bootstrap_leaf_entry(address, AMD64_BOOTSTRAP_LEAF_RX) | AMD64_BOOTSTRAP_PTE_USER;
        else if (address == layout.data_end - 2 * SMOKE_PAGE_SIZE)
            expected = amd64_bootstrap_leaf_entry(address, AMD64_BOOTSTRAP_LEAF_RW_NX) | AMD64_BOOTSTRAP_PTE_USER;
        else if (address == layout.data_end - SMOKE_PAGE_SIZE)
            expected = amd64_bootstrap_leaf_entry(address, AMD64_BOOTSTRAP_LEAF_RW_NX);
#endif

#endif
        if (!expected || add_page(tables, address, expected) != 0 ||
            smoke_leaf(tables, address) != expected)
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
