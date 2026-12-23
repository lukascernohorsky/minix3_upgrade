/* Host-only: ordinary hierarchy footprint examples. No memory access. */
#include "paging_budget.h"
#include "paging_math.h"
#include <assert.h>
#include <stdio.h>

int main(void)
{
    const uint64_t page = AMD64_BOOTSTRAP_PAGE_SIZE;
    assert(amd64_paging_table_budget(page, 2 * page, 4 * page) == 4);
    assert(amd64_paging_table_budget(page, (UINT64_C(1) << 21) - page, (UINT64_C(1) << 21) + page) == 5);
    assert(amd64_paging_table_budget(page, (UINT64_C(1) << 30) - page, (UINT64_C(1) << 30) + page) == 7);
    assert(amd64_paging_table_budget(page, (UINT64_C(1) << 39) - page, (UINT64_C(1) << 39) + page) == 9);
    puts("PASS: native four-level table page budget across 2 MiB, 1 GiB and 512 GiB (host integers only)");
    return 0;
}
