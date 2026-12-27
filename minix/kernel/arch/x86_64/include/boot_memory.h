#ifndef MINIX_AMD64_BOOT_MEMORY_H
#define MINIX_AMD64_BOOT_MEMORY_H

#include <stddef.h>
#include <machine/minix_bootinfo.h>
#include "bootstrap_memory.h"

#define AMD64_BOOT_MAX_RESERVED 32

/* Caller-owned physical intervals, rounded outward to whole pages. */
struct amd64_boot_reservation {
    uint64_t base, end;
};

struct amd64_boot_memory_plan {
    struct minix_amd64_boot_memory map[MINIX_AMD64_BOOT_MAX_RANGES];
    struct minix_amd64_boot_module modules[MINIX_AMD64_MAX_MODULES];
    size_t map_count, module_count, kernel_index;
    uint64_t admitted_pages, high_pages, withheld_low_pages, high_phys;
};

/* Convert validated firmware inventory, without reclaiming or allocating
 * anything. On failure the output remains unchanged. The caller must supply
 * ALL occupied intervals, not only modules (kernel, tables, stack, handoff).
 * Until the VM bitmap is replaced, memory above 4 GiB is accounted but not
 * admitted, and modules must fit below that boundary. */
int amd64_boot_memory_plan(const struct amd64_bootstrap_inventory *,
    uint64_t physical_limit, const struct amd64_boot_reservation *, size_t,
    const struct minix_amd64_boot_module *, size_t, size_t,
    struct amd64_boot_memory_plan *);

struct kinfo;
int amd64_kernel_prepare_boot_memory(struct kinfo *,
    const struct amd64_bootstrap_inventory *, uint64_t,
    const struct amd64_boot_reservation *, size_t,
    const struct minix_amd64_boot_module *, size_t, size_t);
#endif
