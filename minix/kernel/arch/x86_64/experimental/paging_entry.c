#include "paging_entry.h"

uint64_t
amd64_bootstrap_table_entry(uint64_t frame)
{
    if (frame & ~AMD64_BOOTSTRAP_PTE_ADDR)
        return 0;
    return frame | AMD64_BOOTSTRAP_PTE_PRESENT | AMD64_BOOTSTRAP_PTE_WRITE;
}

uint64_t
amd64_bootstrap_leaf_entry(uint64_t frame, enum amd64_bootstrap_leaf_access access)
{
    if (frame & ~AMD64_BOOTSTRAP_PTE_ADDR)
        return 0;

    uint64_t flags = AMD64_BOOTSTRAP_PTE_PRESENT;
    switch (access) {
    case AMD64_BOOTSTRAP_LEAF_RX:
        break;
    case AMD64_BOOTSTRAP_LEAF_RO_NX:
        flags |= AMD64_BOOTSTRAP_PTE_NX;
        break;
    case AMD64_BOOTSTRAP_LEAF_RW_NX:
        flags |= AMD64_BOOTSTRAP_PTE_NX | AMD64_BOOTSTRAP_PTE_WRITE;
        break;
    default:
        return 0;
    }
    return frame | flags;
}
