/* Host-only native paging geometry. Synthetic addresses are integers only. */
#include "paging_math.h"
#include <assert.h>
#include <stdio.h>

int main(void)
{
    const uint64_t low = (UINT64_C(1) << 39) | (UINT64_C(2) << 30) |
        (UINT64_C(3) << 21) | (UINT64_C(4) << 12);
    assert(amd64_paging_canonical_4level(low));
    assert(amd64_paging_index(low, 4) == 1);
    assert(amd64_paging_index(low, 3) == 2);
    assert(amd64_paging_index(low, 2) == 3);
    assert(amd64_paging_index(low, 1) == 4);
    assert(amd64_paging_low_page_range(low, AMD64_BOOTSTRAP_PAGE_SIZE));
    uint64_t composed;
    assert(amd64_paging_compose(1, 2, 3, 4, 17, &composed) == 0);
    assert(composed == low + 17);

    const uint64_t high = AMD64_PAGING_HIGH_START |
        (UINT64_C(5) << 39) | (UINT64_C(6) << 30) |
        (UINT64_C(7) << 21) | (UINT64_C(8) << 12);
    assert(amd64_paging_canonical_4level(high));
    assert(amd64_paging_index(high, 4) == 261);
    assert(amd64_paging_index(high, 3) == 6);
    assert(amd64_paging_index(high, 2) == 7);
    assert(amd64_paging_index(high, 1) == 8);
    assert(!amd64_paging_low_page_range(high, AMD64_BOOTSTRAP_PAGE_SIZE));
    assert(amd64_paging_compose(261, 6, 7, 8, 25, &composed) == 0);
    assert(composed == high + 25);

    const uint64_t last = AMD64_BOOTSTRAP_LOW_END - AMD64_BOOTSTRAP_PAGE_SIZE;
    assert(amd64_paging_low_page_range(last, AMD64_BOOTSTRAP_PAGE_SIZE));
    assert(amd64_paging_index(last, 4) == 255);
    assert(amd64_paging_index(last, 3) == 511);
    assert(amd64_paging_index(last, 2) == 511);
    assert(amd64_paging_index(last, 1) == 511);
    puts("PASS: native four-level page index and canonical address math (host integers only)");
    return 0;
}
