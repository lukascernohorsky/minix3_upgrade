#include "bootstrap_memory_accounting.h"
#include <assert.h>
#include <stdio.h>

int main(void)
{
    const uint64_t boundary = UINT64_C(1) << 32;
    const uint64_t page = AMD64_BOOTSTRAP_PAGE_SIZE;
    /* Ordinary normalized metadata: low range, crossing 4 GiB, high range. */
    const struct amd64_bootstrap_inventory inventory = {
        .conventional_pages = 11,
        .region_count = 3,
        .regions = {
            { boundary - 20 * page, boundary - 16 * page, 8 },
            { boundary - 2 * page, boundary + 3 * page, 8 },
            { boundary + 8 * page, boundary + 10 * page, 8 }
        }
    };
    struct amd64_bootstrap_memory_accounting result;
    assert(amd64_bootstrap_memory_account(&inventory, UINT64_C(1) << 48, &result) == 0);
    assert(result.below_4g_pages == 6 && result.at_or_above_4g_pages == 5 &&
        result.largest_region_pages == 5);
    const struct amd64_bootstrap_inventory low = {
        .conventional_pages = 2, .region_count = 1,
        .regions = {{ boundary - 2 * page, boundary, 8 }}
    };
    assert(amd64_bootstrap_memory_account(&low, boundary, &result) == 0);
    assert(result.below_4g_pages == 2 && result.at_or_above_4g_pages == 0 &&
        result.largest_region_pages == 2);
    const struct amd64_bootstrap_inventory high = {
        .conventional_pages = 2, .region_count = 1,
        .regions = {{ boundary, boundary + 2 * page, 8 }}
    };
    assert(amd64_bootstrap_memory_account(&high, UINT64_C(1) << 48, &result) == 0);
    assert(result.below_4g_pages == 0 && result.at_or_above_4g_pages == 2 &&
        result.largest_region_pages == 2);
    /* Adjacent normalized regions with different attributes remain separate. */
    const struct amd64_bootstrap_inventory adjacent = {
        .conventional_pages = 6, .region_count = 2,
        .regions = {{ boundary, boundary + 3 * page, 8 },
            { boundary + 3 * page, boundary + 6 * page, 16 }}
    };
    assert(amd64_bootstrap_memory_account(&adjacent, UINT64_C(1) << 48, &result) == 0);
    assert(result.at_or_above_4g_pages == 6 && result.largest_region_pages == 3);
    puts("PASS: native physical memory accounting across 4 GiB (host metadata only)");
    return 0;
}
