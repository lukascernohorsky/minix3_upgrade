#include "private_paging.h"
#include <stdio.h>
#include <stdlib.h>

#define CHECK(x) do { if (!(x)) return __LINE__; } while (0)
int main(void)
{
    size_t bytes = SMOKE_DATA_PAGES * SMOKE_PAGE_SIZE;
    uintptr_t data = (uintptr_t)aligned_alloc(SMOKE_PAGE_SIZE, bytes);
    CHECK(data);
    for (int above = 0; above <= 1; ++above) {
        uintptr_t code = above ? data + bytes : data - SMOKE_CODE_BYTES;
        struct amd64_bootstrap_owned_layout layout;
        CHECK(!amd64_bootstrap_owned_layout(code, data, &layout));
        for (unsigned who = 0; who < 2; ++who) {
            struct smoke_tables t = {
                (void *)(layout.table_base + who*SMOKE_TABLE_PAGES/2*SMOKE_PAGE_SIZE), 0
            };
            CHECK(!smoke_build_tables(&t,code,data,SMOKE_CPU_NATIVE_TSS_RW));
            for (unsigned i = 0; i < SMOKE_CODE_PAGES; i++) {
                uintptr_t va = code + i*SMOKE_PAGE_SIZE;
                uint64_t rx = va | AMD64_BOOTSTRAP_PTE_PRESENT;
#ifdef MINIX_BOOT_CORE
                if (i >= AMD64_CORE_RX_PAGES)
                    rx |= AMD64_BOOTSTRAP_PTE_WRITE | AMD64_BOOTSTRAP_PTE_NX;
#endif
                CHECK(smoke_leaf(&t,va) == rx);
            }
            for (unsigned i = 0; i < SMOKE_DATA_PAGES; i++) {
                uintptr_t va = data + i*SMOKE_PAGE_SIZE;
                uintptr_t own = layout.data_end - (6-2*who)*SMOKE_PAGE_SIZE;
                uint64_t leaf = smoke_leaf(&t,va);
                CHECK((leaf & AMD64_BOOTSTRAP_PTE_ADDR) == va);
                CHECK(!!(leaf & AMD64_BOOTSTRAP_PTE_USER) ==
                    (va == own || va == own+SMOKE_PAGE_SIZE));
                CHECK(!!(leaf & AMD64_BOOTSTRAP_PTE_NX) == (va != own));
                CHECK(!(leaf & AMD64_BOOTSTRAP_PTE_WRITE) ||
                    (leaf & AMD64_BOOTSTRAP_PTE_NX));
            }
        }
    }
    free((void *)data);
    puts("PASS: both private roots, supervisor RX above and below data, private user W^X");
    return 0;
}
