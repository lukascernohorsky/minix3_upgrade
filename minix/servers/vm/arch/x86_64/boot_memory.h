#ifndef MINIX_VM_NATIVE_BOOT_MEMORY_H
#define MINIX_VM_NATIVE_BOOT_MEMORY_H
#include <machine/minix_bootinfo.h>
#include <minix/const.h>
#include <stddef.h>
#include <stdint.h>
_Static_assert(NR_MEMS == MINIX_AMD64_BOOT_MAX_RANGES, "same kernel/VM map capacity");

/* The legacy physical allocator currently has a fixed 4 GiB bitmap.
 * Reject unrepresentable or overlapping ranges before it sees them.
 * Input records are kernel-normalized free memory, not firmware records.
 */
static inline int
vm_native_boot_memory_valid(const struct minix_amd64_boot_memory *map,
    size_t count)
{
    size_t i, j;
    const uint64_t limit = MINIX_AMD64_BOOT_ALLOC_LIMIT;

    if (map == NULL || count == 0 || count > NR_MEMS)
        return 0;
    for (i = 0; i < count; ++i) {
        uint64_t base = map[i].mm_base_addr, len = map[i].mm_length;
        if (len == 0 || base < MINIX_AMD64_BOOT_PAGE_SIZE || base >= limit ||
            len > limit - base || ((base | len) & (MINIX_AMD64_BOOT_PAGE_SIZE - 1)))
            return 0;
        for (j = 0; j < i; ++j) {
            uint64_t prev = map[j].mm_base_addr;
            if (base < prev + map[j].mm_length && prev < base + len)
                return 0;
        }
    }
    return 1;
}
#endif
