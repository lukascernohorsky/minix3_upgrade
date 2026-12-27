#include "paging_budget.h"
#include "paging_math.h"
#include "bootstrap_owned_layout.h"

uint32_t
amd64_paging_table_budget(uint64_t code, uint64_t data, uint64_t data_end)
{
    if (code >= AMD64_BOOTSTRAP_LOW_END || data_end <= data ||
        data_end > AMD64_BOOTSTRAP_LOW_END ||
        ((code | data | data_end) & (AMD64_BOOTSTRAP_PAGE_SIZE - 1)))
        return 0;

    /* For each non-root table level count the distinct address prefixes.
     * A contiguous range crosses every prefix between its endpoints;
     * the singleton contributes one only if not already counted. */
    /* The lower-half limit bounds a 2 MiB prefix to 26 significant bits.
     * Counting at all three levels fits comfortably in uint32_t. */
    uint32_t start = data >> 21;
    uint32_t end = (data_end - 1) >> 21;
    uint32_t single = code >> 21;
#ifdef MINIX_NATIVE_USER_SMOKE
    if (!amd64_paging_low_page_range(code, AMD64_BOOTSTRAP_CODE_PAGES * AMD64_BOOTSTRAP_PAGE_SIZE))
        return 0;
    uint32_t second = (code + (AMD64_BOOTSTRAP_CODE_PAGES-1)*AMD64_BOOTSTRAP_PAGE_SIZE) >> 21;
#endif
    uint32_t pages = 1;
    for (unsigned level = 1; level < AMD64_PAGING_LEVELS; ++level) {
        pages += end - start + 1;
        if (single < start || single > end)
            ++pages;
#ifdef MINIX_NATIVE_USER_SMOKE
        if (second != single && (second < start || second > end))
            ++pages;
        second >>= AMD64_PAGING_INDEX_BITS;
#endif
        start >>= AMD64_PAGING_INDEX_BITS;
        end >>= AMD64_PAGING_INDEX_BITS;
        single >>= AMD64_PAGING_INDEX_BITS;
    }
    return pages;
}
