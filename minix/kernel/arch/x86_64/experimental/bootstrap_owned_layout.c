#include "bootstrap_owned_layout.h"

int
amd64_bootstrap_owned_layout(uint64_t code, uint64_t data,
    struct amd64_bootstrap_owned_layout *layout)
{
    const uint64_t page = AMD64_BOOTSTRAP_PAGE_SIZE;
    const uint64_t bytes = AMD64_BOOTSTRAP_DATA_PAGES * page;
    if (!layout || !code || !data || ((code | data) & (page - 1)) ||
        code > AMD64_BOOTSTRAP_LOW_END - page ||
        data > AMD64_BOOTSTRAP_LOW_END - bytes ||
        (code < data + bytes && data < code + page))
        return -1;

    layout->map_base = data + page;
    layout->stack_base = layout->map_base + AMD64_BOOTSTRAP_MAP_PAGES * page;
    layout->cpu_base = layout->stack_base + AMD64_BOOTSTRAP_STACK_PAGES * page;
    layout->table_base = layout->cpu_base + AMD64_BOOTSTRAP_CPU_PAGES * page;
    layout->data_end = data + bytes;
    return 0;
}
