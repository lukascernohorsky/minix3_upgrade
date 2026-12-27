#include "bootstrap_owned_leaf.h"
#include "paging_entry.h"

uint64_t
amd64_bootstrap_owned_leaf(const struct amd64_bootstrap_owned_layout *layout,
    uint64_t code, uint64_t data, uint64_t address)
{
#ifdef MINIX_BOOT_CORE
    if (address >= code && address-code >= AMD64_CORE_RX_PAGES*AMD64_BOOTSTRAP_PAGE_SIZE &&
        address-code < AMD64_BOOTSTRAP_CODE_PAGES*AMD64_BOOTSTRAP_PAGE_SIZE)
        return amd64_bootstrap_leaf_entry(address, AMD64_BOOTSTRAP_LEAF_RW_NX);
#endif
    if (address == code
#ifdef MINIX_BOOT_PAIR
        || (address > code && address-code < AMD64_BOOTSTRAP_CODE_PAGES*AMD64_BOOTSTRAP_PAGE_SIZE &&
            (address-code) % AMD64_BOOTSTRAP_PAGE_SIZE == 0)
#elif defined(MINIX_NATIVE_USER_SMOKE)
        || address == code + AMD64_BOOTSTRAP_PAGE_SIZE
#endif
        )
        return amd64_bootstrap_leaf_entry(address, AMD64_BOOTSTRAP_LEAF_RX);
    if (address < data || address >= layout->data_end)
        return 0;
    enum amd64_bootstrap_leaf_access access = AMD64_BOOTSTRAP_LEAF_RO_NX;
    if (address >= layout->stack_base && address < layout->cpu_base)
        access = AMD64_BOOTSTRAP_LEAF_RW_NX;
    return amd64_bootstrap_leaf_entry(address, access);
}
