#ifndef MINIX_AMD64_SMOKE_PRIVATE_PAGING_H
#define MINIX_AMD64_SMOKE_PRIVATE_PAGING_H
#include "payload_contract.h"
#include <stddef.h>
#include "bootstrap_paging.h"
_Static_assert(SMOKE_PAGE_SIZE == AMD64_BOOTSTRAP_PAGE_SIZE, "handoff page size");

/* Only builds the fixed test address space. It is not a general mapper. */
struct smoke_tables {
    uint64_t *base;
    size_t used;
};
enum smoke_cpu_permissions { SMOKE_CPU_LEGACY_RO, SMOKE_CPU_NATIVE_TSS_RW };
int smoke_build_tables(struct smoke_tables *, uint64_t code, uint64_t data,
    enum smoke_cpu_permissions);
uint64_t smoke_leaf(const struct smoke_tables *, uint64_t address);
#endif
