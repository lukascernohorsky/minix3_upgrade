#include <minix/type.h>
#include <minix/param.h>
#include "include/boot_memory.h"

_Static_assert(MINIX_AMD64_BOOT_MAX_RANGES <= MAXMEMMAP,
    "native boot map fits kinfo");
_Static_assert(sizeof(((kinfo_t *)0)->mem_high_phys) == sizeof(uint64_t),
    "native physical memory boundary is not narrowed");

int
amd64_kernel_prepare_boot_memory(struct kinfo *info,
    const struct amd64_bootstrap_inventory *inventory, uint64_t physical_limit,
    const struct amd64_boot_reservation *reserved, size_t reserved_count,
    const struct minix_amd64_boot_module *modules, size_t module_count,
    size_t kernel_index)
{
    struct amd64_boot_memory_plan p;
    if (!info || amd64_boot_memory_plan(inventory, physical_limit, reserved,
        reserved_count, modules, module_count, kernel_index, &p))
        return -1;

    /* Only these boot fields are owned by this producer. Clear stale tails. */
    for (size_t i = 0; i < MAXMEMMAP; ++i) {
        if (i < p.map_count)
            info->memmap[i] = p.map[i];
        else
            info->memmap[i] = (struct minix_amd64_boot_memory){0, 0};
    }
    for (size_t i = 0; i < MINIX_AMD64_MAX_MODULES; ++i)
        info->module_list[i] = p.modules[i];
    info->mmap_size = (int)p.map_count;
    info->mods_with_kernel = (int)p.module_count;
    info->kern_mod = (int)p.kernel_index;
    info->mem_high_phys = p.high_phys;
    return 0;
}
