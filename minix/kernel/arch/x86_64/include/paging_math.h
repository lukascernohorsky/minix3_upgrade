#ifndef MINIX_AMD64_PAGING_MATH_H
#define MINIX_AMD64_PAGING_MATH_H

#include <stdint.h>
#include "bootstrap_paging.h"

/* Native four-level, 4 KiB virtual-address geometry. Pure integer
 * operations; these helpers do not walk, map or dereference addresses. */
#define AMD64_PAGING_LEVELS 4u
#define AMD64_PAGING_PAGE_SHIFT 12u
#define AMD64_PAGING_INDEX_BITS 9u
#define AMD64_PAGING_HIGH_START UINT64_C(0xffff800000000000)

static inline int
amd64_paging_canonical_4level(uint64_t address)
{
    return address < AMD64_BOOTSTRAP_LOW_END || address >= AMD64_PAGING_HIGH_START;
}

/* Level 1 = PT, 2 = PD, 3 = PDPT, 4 = PML4. Invalid levels return the
 * sentinel outside the 512 possible table indices. */
static inline unsigned
amd64_paging_index(uint64_t address, unsigned level)
{
    if (!level || level > AMD64_PAGING_LEVELS)
        return AMD64_BOOTSTRAP_ENTRIES_PER_TABLE;
    return (unsigned)((address >> (AMD64_PAGING_PAGE_SHIFT +
        AMD64_PAGING_INDEX_BITS * (level - 1))) &
        (AMD64_BOOTSTRAP_ENTRIES_PER_TABLE - 1));
}

/* Compose a canonical address from ordinary table indices and a page offset. */
static inline int
amd64_paging_compose(unsigned pml4, unsigned pdpt, unsigned pd, unsigned pt,
    unsigned offset, uint64_t *address)
{
    if (!address || pml4 >= AMD64_BOOTSTRAP_ENTRIES_PER_TABLE ||
        pdpt >= AMD64_BOOTSTRAP_ENTRIES_PER_TABLE ||
        pd >= AMD64_BOOTSTRAP_ENTRIES_PER_TABLE ||
        pt >= AMD64_BOOTSTRAP_ENTRIES_PER_TABLE ||
        offset >= AMD64_BOOTSTRAP_PAGE_SIZE)
        return -1;
    uint64_t value = ((uint64_t)pml4 << 39) | ((uint64_t)pdpt << 30) |
        ((uint64_t)pd << 21) | ((uint64_t)pt << 12) | offset;
    if (value & AMD64_BOOTSTRAP_LOW_END)
        value |= AMD64_PAGING_HIGH_START;
    *address = value;
    return 0;
}

/* The existing experimental identity mapper is deliberately restricted to
 * nonzero, page-aligned lower-half ranges. High-half indices can be
 * computed for future kernel architecture use, but are never mapped here. */
static inline int
amd64_paging_low_page_range(uint64_t base, uint64_t bytes)
{
    const uint64_t mask = AMD64_BOOTSTRAP_PAGE_SIZE - 1;
    return base && bytes && !((base | bytes) & mask) &&
        base < AMD64_BOOTSTRAP_LOW_END && bytes <= AMD64_BOOTSTRAP_LOW_END - base;
}
#endif
