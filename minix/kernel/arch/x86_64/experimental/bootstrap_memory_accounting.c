#include "bootstrap_memory_accounting.h"

int
amd64_bootstrap_memory_account(const struct amd64_bootstrap_inventory *inventory,
    uint64_t physical_limit, struct amd64_bootstrap_memory_accounting *result)
{
    const uint64_t page = AMD64_BOOTSTRAP_PAGE_SIZE;
    const uint64_t boundary = UINT64_C(1) << 32;
    uint64_t below = 0, total = 0, previous_end = 0, largest = 0;
    if (!inventory || !result || !inventory->region_count ||
        inventory->region_count > AMD64_BOOTSTRAP_MAX_CONVENTIONAL_REGIONS ||
        physical_limit < boundary || physical_limit > (UINT64_C(1) << 52) ||
        (physical_limit & (page - 1)))
        return -1;

    for (uint64_t i = 0; i < inventory->region_count; ++i) {
        const struct amd64_bootstrap_region *r = &inventory->regions[i];
        if (r->base >= r->end || r->base < previous_end ||
            r->end > physical_limit || ((r->base | r->end) & (page - 1)))
            return -1;
        const uint64_t pages = (r->end - r->base) / page;
        total += pages;
        if (pages > largest)
            largest = pages;
        if (r->base < boundary) {
            uint64_t low_end = r->end < boundary ? r->end : boundary;
            below += (low_end - r->base) / page;
        }
        previous_end = r->end;
    }
    if (total != inventory->conventional_pages)
        return -1;
    result->below_4g_pages = below;
    result->at_or_above_4g_pages = total - below;
    result->largest_region_pages = largest;
    return 0;
}
