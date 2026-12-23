#ifndef MINIX_AMD64_BOOTSTRAP_MEMORY_ACCOUNTING_H
#define MINIX_AMD64_BOOTSTRAP_MEMORY_ACCOUNTING_H

#include "bootstrap_memory.h"

struct amd64_bootstrap_memory_accounting {
    uint64_t below_4g_pages;
    uint64_t at_or_above_4g_pages;
    /* Largest normalized region, not a reservation or available allocation. */
    uint64_t largest_region_pages;
};

/* Account normalized firmware metadata against the observed CPU limit.
 * No range is allocated, mapped, reclaimed or dereferenced. */
int amd64_bootstrap_memory_account(const struct amd64_bootstrap_inventory *,
    uint64_t physical_limit, struct amd64_bootstrap_memory_accounting *);
#endif
