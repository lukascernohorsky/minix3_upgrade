/* Host-only: format ordinary synthetic frame values without any access. */
#include "paging_entry.h"
#include <assert.h>
#include <stdio.h>

int main(void)
{
    const uint64_t frame = UINT64_C(0x0000123456789000);
    uint64_t table = amd64_bootstrap_table_entry(frame);
    uint64_t rx = amd64_bootstrap_leaf_entry(frame, AMD64_BOOTSTRAP_LEAF_RX);
    uint64_t ro = amd64_bootstrap_leaf_entry(frame, AMD64_BOOTSTRAP_LEAF_RO_NX);
    uint64_t rw = amd64_bootstrap_leaf_entry(frame, AMD64_BOOTSTRAP_LEAF_RW_NX);
    assert(table == (frame | AMD64_BOOTSTRAP_PTE_PRESENT | AMD64_BOOTSTRAP_PTE_WRITE));
    assert(rx == (frame | AMD64_BOOTSTRAP_PTE_PRESENT));
    assert(ro == (frame | AMD64_BOOTSTRAP_PTE_PRESENT | AMD64_BOOTSTRAP_PTE_NX));
    assert(rw == (frame | AMD64_BOOTSTRAP_PTE_PRESENT | AMD64_BOOTSTRAP_PTE_NX | AMD64_BOOTSTRAP_PTE_WRITE));
    assert(amd64_bootstrap_entry_frame(table) == frame);
    assert(amd64_bootstrap_entry_frame(rx) == frame);
    assert(amd64_bootstrap_entry_frame(ro) == frame);
    assert(amd64_bootstrap_entry_frame(rw) == frame);
    puts("PASS: native bootstrap table and leaf entry format (host integers only)");
    return 0;
}
