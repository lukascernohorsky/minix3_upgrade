#ifndef MINIX_VM_BOOT_MODULE_SOURCE_H
#define MINIX_VM_BOOT_MODULE_SOURCE_H

#include <sys/types.h>
#include <sys/errno.h>
#include <stdint.h>
#include <minix/type.h>

/* The physical module is immutable while VM loads it. Validate the entire
 * half-open extent, then a requested byte range, before a physical copy.
 * Do not change the result on failure, narrow offsets, or read padding
 * belonging to an adjacent boot module. This is shared by i386 and amd64. */
static inline int
vm_boot_module_range(const struct boot_image *module, off_t offset,
    size_t bytes, phys_bytes *address)
{
    const phys_bytes max = (phys_bytes)-1;
    if (!module || !address || offset < 0 || !module->len ||
        module->len > max - module->start_addr ||
        (uint64_t)offset > (uint64_t)module->len ||
        (uint64_t)bytes > (uint64_t)module->len - (uint64_t)offset)
        return EINVAL;
    *address = module->start_addr + (phys_bytes)offset;
    return 0;
}

/* libexec consumes signed off_t file lengths on both targets. */
static inline int
vm_boot_module_file_size(const struct boot_image *module, off_t *bytes)
{
    phys_bytes first;
    if (!bytes || vm_boot_module_range(module, 0, 0, &first))
        return EINVAL;
    const uint64_t length = module->len;
    if (length > INT64_MAX)
        return EINVAL;
    *bytes = (off_t)length;
    return 0;
}

static inline int
vm_boot_module_header_bytes(const struct boot_image *module, size_t capacity,
    size_t *bytes)
{
    phys_bytes first;
    if (!bytes || !capacity || vm_boot_module_range(module, 0, 0, &first))
        return EINVAL;
    *bytes = (uint64_t)module->len < (uint64_t)capacity ?
        (size_t)module->len : capacity;
    return 0;
}
#endif
