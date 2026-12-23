#include "bootstrap_memory.h"
#include <assert.h>
#include <stdio.h>

struct descriptor48 {
    struct amd64_efi_memory_descriptor prefix;
    uint64_t tail;
};
_Static_assert(sizeof(struct descriptor48) == 48, "larger firmware stride");

int main(void)
{
    const uint64_t page = AMD64_BOOTSTRAP_PAGE_SIZE;
    const uint64_t base = UINT64_C(0x100000000);
    const struct descriptor48 map[] = {
        {{ AMD64_EFI_CONVENTIONAL_MEMORY, 0, base + 16 * page, 0, 10, 8 }, 11},
        {{ AMD64_EFI_LOADER_CODE, 0, base, 0, 1, 0 }, 22},
        {{ AMD64_EFI_LOADER_DATA, 0, base + page, 0, 8, 0 }, 33},
        {{ AMD64_EFI_CONVENTIONAL_MEMORY, 0, base + 32 * page, 0, 5, 0 }, 44},
        {{ AMD64_EFI_CONVENTIONAL_MEMORY, 0, base + 12 * page, 0, 4, 8 }, 55},
        {{ AMD64_EFI_CONVENTIONAL_MEMORY, 0, base + 26 * page, 0, 4, 1 }, 66}
    };
    struct amd64_bootstrap_inventory result;
    assert(amd64_bootstrap_inventory(map, sizeof(map), sizeof(map[0]),
        base, page, base + page, 8 * page, &result) == 0);
    assert(result.descriptor_count == 6 && result.conventional_count == 4 &&
        result.conventional_pages == 23);
    assert(result.region_count == 3 &&
        result.regions[0].base == base + 12 * page &&
        result.regions[0].end == base + 26 * page &&
        result.regions[0].attributes == 8 &&
        result.regions[1].base == base + 26 * page &&
        result.regions[1].end == base + 30 * page &&
        result.regions[1].attributes == 1 &&
        result.regions[2].base == base + 32 * page &&
        result.regions[2].end == base + 37 * page);
    const struct amd64_efi_memory_descriptor native[] = {
        map[0].prefix, map[1].prefix, map[2].prefix, map[3].prefix, map[4].prefix, map[5].prefix
    };
    assert(amd64_bootstrap_inventory(native, sizeof(native), sizeof(native[0]),
        base, page, base + page, 8 * page, &result) == 0);
    assert(result.descriptor_count == 6 && result.conventional_count == 4 &&
        result.conventional_pages == 23);
    assert(result.region_count == 3 &&
        result.regions[0].base == base + 12 * page &&
        result.regions[0].end == base + 26 * page &&
        result.regions[0].attributes == 8 &&
        result.regions[1].base == base + 26 * page &&
        result.regions[1].end == base + 30 * page &&
        result.regions[1].attributes == 1 &&
        result.regions[2].base == base + 32 * page &&
        result.regions[2].end == base + 37 * page);
    puts("PASS: native firmware memory inventory (host fixture, no allocation)");
    return 0;
}
