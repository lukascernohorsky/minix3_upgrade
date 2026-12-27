#ifndef MINIX_AMD64_BOOTSTRAP_PAGING_H
#define MINIX_AMD64_BOOTSTRAP_PAGING_H

#include <stdint.h>

/* Four-level, 4 KiB page translations for the experimental native bootstrap.
 * The current kernel and its VM do not use these definitions yet. */
#define AMD64_BOOTSTRAP_PAGE_SIZE UINT64_C(4096)
#define AMD64_BOOTSTRAP_PTE_PRESENT UINT64_C(1)
#define AMD64_BOOTSTRAP_PTE_WRITE UINT64_C(2)
#define AMD64_BOOTSTRAP_PTE_USER UINT64_C(4)
#define AMD64_BOOTSTRAP_PTE_NX (UINT64_C(1) << 63)
#define AMD64_BOOTSTRAP_PTE_ADDR UINT64_C(0x000ffffffffff000)
#define AMD64_BOOTSTRAP_LOW_END (UINT64_C(1) << 47)
#define AMD64_BOOTSTRAP_ENTRIES_PER_TABLE 512u

_Static_assert(AMD64_BOOTSTRAP_ENTRIES_PER_TABLE * sizeof(uint64_t) ==
    AMD64_BOOTSTRAP_PAGE_SIZE, "one native page table per page");

#endif
