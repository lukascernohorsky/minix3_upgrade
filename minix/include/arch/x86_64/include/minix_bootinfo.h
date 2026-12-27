#ifndef MINIX_AMD64_BOOTINFO_H
#define MINIX_AMD64_BOOTINFO_H
#include <stdint.h>

/* Internal native kernel/VM handoff records, NOT Multiboot wire structs.
 * Firmware/loader input must be validated and converted by the kernel.
 * The module interval is half-open [mod_start, mod_end).
 */
#define MINIX_AMD64_MAX_MODULES 20
#define MINIX_AMD64_BOOT_MAX_RANGES 16
#define MINIX_AMD64_BOOT_PAGE_SIZE UINT64_C(4096)
#define MINIX_AMD64_BOOT_ALLOC_LIMIT (UINT64_C(1) << 32)
struct minix_amd64_boot_module {
    uint64_t mod_start, mod_end;
};
struct minix_amd64_boot_memory {
    uint64_t mm_base_addr, mm_length;
};
_Static_assert(sizeof(struct minix_amd64_boot_module) == 16,
    "native module record");
_Static_assert(sizeof(struct minix_amd64_boot_memory) == 16,
    "native memory record");

/* Kernel and VM must enumerate the same service modules. Only the
 * non-kernel records are in image[] order. The loader records the kernel
 * position separately. VM frees whole pages, so services cannot share
 * even the padding of their last page with another module. */
static inline int
minix_amd64_service_index(int ordinal, int count, int kernel)
{
    if (count < 2 || count > MINIX_AMD64_MAX_MODULES ||
        kernel < 0 || kernel >= count || ordinal < 0 || ordinal >= count-1)
        return -1;
    return ordinal + (ordinal >= kernel);
}

static inline int
minix_amd64_services_valid(const struct minix_amd64_boot_module *modules,
    int count, int kernel, int services)
{
    if (!modules || count < 2 || count > MINIX_AMD64_MAX_MODULES ||
        services != count-1 || kernel < 0 || kernel >= count)
        return 0;
    for (int i = 0; i < count; ++i) {
        uint64_t base = modules[i].mod_start, end = modules[i].mod_end;
        if (base < MINIX_AMD64_BOOT_PAGE_SIZE || base >= end ||
            end > MINIX_AMD64_BOOT_ALLOC_LIMIT ||
            (i != kernel && base % MINIX_AMD64_BOOT_PAGE_SIZE))
            return 0;
        uint64_t first = base / MINIX_AMD64_BOOT_PAGE_SIZE;
        uint64_t last = (end-1) / MINIX_AMD64_BOOT_PAGE_SIZE;
        for (int j = 0; j < i; ++j)
            if (first <= (modules[j].mod_end-1) / MINIX_AMD64_BOOT_PAGE_SIZE &&
                last >= modules[j].mod_start / MINIX_AMD64_BOOT_PAGE_SIZE)
                return 0;
    }
    return 1;
}
#endif
