#ifndef MINIX_AMD64_SMOKE_PRIVATE_PAGING_H
#define MINIX_AMD64_SMOKE_PRIVATE_PAGING_H
#include "payload_contract.h"
#include <stddef.h>
#define SMOKE_PTE_PRESENT UINT64_C(1)
#define SMOKE_PTE_WRITE UINT64_C(2)
#define SMOKE_PTE_NX (UINT64_C(1) << 63)
#define SMOKE_PTE_ADDR UINT64_C(0x000ffffffffff000)
#define SMOKE_LOW_END (UINT64_C(1) << 47)
#define SMOKE_ENTRIES_PER_TABLE 512u

/* Only builds the fixed test address space. It is not a general mapper. */
struct smoke_tables {
    uint64_t *base;
    size_t used;
};
int smoke_build_tables(struct smoke_tables *, uint64_t code, uint64_t data);
uint64_t smoke_leaf(const struct smoke_tables *, uint64_t address);
#endif
