#ifndef MINIX_AMD64_BOOTSTRAP_OWNED_LEAF_H
#define MINIX_AMD64_BOOTSTRAP_OWNED_LEAF_H

#include "bootstrap_owned_layout.h"

/* Calculate the expected leaf metadata for a page in the already-owned
 * bootstrap layout. This is not a mapping API and touches no page table.
 * Zero means no leaf is specified for this numerical address. */
uint64_t amd64_bootstrap_owned_leaf(const struct amd64_bootstrap_owned_layout *,
    uint64_t code, uint64_t data, uint64_t address);

#endif
