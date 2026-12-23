#include "bootstrap_owned_leaf.h"
#include "paging_entry.h"
#include <assert.h>
#include <stdio.h>

int main(void)
{
    const uint64_t page = AMD64_BOOTSTRAP_PAGE_SIZE;
    const uint64_t code = UINT64_C(0x100000000);
    const uint64_t data = code + 2 * page;
    struct amd64_bootstrap_owned_layout layout;
    assert(amd64_bootstrap_owned_layout(code, data, &layout) == 0);
    assert(amd64_bootstrap_owned_leaf(&layout, code, data, code) ==
        (code | AMD64_BOOTSTRAP_PTE_PRESENT));
    assert(amd64_bootstrap_owned_leaf(&layout, code, data, code + page) == 0);
    for (uint64_t offset = 0; offset < AMD64_BOOTSTRAP_DATA_PAGES; ++offset) {
        const uint64_t address = data + offset * page;
        uint64_t expected = address | AMD64_BOOTSTRAP_PTE_PRESENT | AMD64_BOOTSTRAP_PTE_NX;
        if (offset >= 17 && offset < 21)
            expected |= AMD64_BOOTSTRAP_PTE_WRITE;
        assert(amd64_bootstrap_owned_leaf(&layout, code, data, address) == expected);
    }
    assert(amd64_bootstrap_owned_leaf(&layout, code, data, layout.data_end) == 0);
    puts("PASS: native owned-leaf metadata plan (host integers only)");
    return 0;
}
