#ifndef MINIX_AMD64_PAGING_ENTRY_H
#define MINIX_AMD64_PAGING_ENTRY_H

#include <stdint.h>
#include "bootstrap_paging.h"

/* Fixed supervisor-only bootstrap leaf policies, not a general VM mapping
 * API. The constructors are pure entry-format arithmetic; the caller
 * still owns all storage and is responsible for CPU address limits. */
enum amd64_bootstrap_leaf_access {
    AMD64_BOOTSTRAP_LEAF_RX,
    AMD64_BOOTSTRAP_LEAF_RO_NX,
    AMD64_BOOTSTRAP_LEAF_RW_NX
};

uint64_t amd64_bootstrap_table_entry(uint64_t frame);
uint64_t amd64_bootstrap_leaf_entry(uint64_t frame,
    enum amd64_bootstrap_leaf_access access);

static inline uint64_t
amd64_bootstrap_entry_frame(uint64_t entry)
{
    return entry & AMD64_BOOTSTRAP_PTE_ADDR;
}
#endif
