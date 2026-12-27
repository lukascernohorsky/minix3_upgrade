#include "pt64_vm_range.h"

static int
as_errno(enum vm_pt64_status status)
{
    switch (status) {
    case VM_PT64_OK: return OK;
    case VM_PT64_NOMEM: return ENOMEM;
    case VM_PT64_EXISTS: return EEXIST;
    case VM_PT64_PROTECTION: return EACCES;
    case VM_PT64_INVALID: return EINVAL;
    case VM_PT64_MISSING:
    case VM_PT64_CORRUPT: return EFAULT;
    }
    return EFAULT;
}

int
pt64_vm_prepare(pt_t *pt, struct vm_pt64_page root, unsigned phys_bits,
    const struct vm_pt64_ops *ops, void *opaque)
{
    if (!pt || pt->state != PT64_VM_EMPTY)
        return EINVAL;
    enum vm_pt64_status status = vm_pt64_init(&pt->pt_tree, root,
        phys_bits, ops, opaque);
    if (status != VM_PT64_OK)
        return as_errno(status);
    pt->pt_virtop = 0;
    pt->state = PT64_VM_INACTIVE;
    return OK;
}

int
pt64_vm_seal(pt_t *pt)
{
    if (!pt || pt->state != PT64_VM_INACTIVE)
        return EBUSY;
    pt->state = PT64_VM_SEALED;
    return OK;
}

static unsigned
mapping_prot(u32_t flags)
{
    unsigned prot = 0;
    if (flags & PTF_WRITE) prot |= VM_PT64_WRITE;
    if (flags & PTF_EXEC) prot |= VM_PT64_EXEC;
    if (flags & PTF_USER) prot |= VM_PT64_USER;
    if (flags & PTF_GLOBAL) prot |= VM_PT64_GLOBAL;
    if (flags & PTF_NOCACHE) prot |= VM_PT64_NOCACHE | VM_PT64_WRITETHROUGH;
    return prot;
}

/* Same checked permission comparison as common pt_writemap WMF_VERIFY:
 * COW may temporarily make an expected writable page read-only.
 * Execute, user, cache, global and frame bits must match exactly.
 */
static int
verify_map(const pt_t *pt, vir_bytes va, phys_bytes phys, size_t pages,
    unsigned prot)
{
    if (pages - 1 > (UINT64_MAX - phys) / VM_PT64_PAGE_SIZE)
        return EINVAL;
    uint64_t last = phys + (uint64_t)(pages - 1) * VM_PT64_PAGE_SIZE;
    if ((phys | last) & ~pt->pt_tree.frame_mask)
        return EINVAL;
    unsigned required = prot & ~(unsigned)VM_PT64_WRITE;
    int r = as_errno(vm_pt64_check_range(&pt->pt_tree, va, pages, required));
    if (r != OK)
        return r;
    for (size_t i = 0; i < pages; ++i) {
        struct vm_pt64_mapping actual;
        uint64_t offset = (uint64_t)i * VM_PT64_PAGE_SIZE;
        r = as_errno(vm_pt64_lookup(&pt->pt_tree, va + offset, &actual));
        if (r != OK)
            return r;
        if (actual.phys != phys + offset ||
            (actual.prot | (prot & VM_PT64_WRITE)) != prot)
            return EFAULT;
    }
    return OK;
}

int
pt64_vm_write(pt_t *pt, vir_bytes va, phys_bytes phys, size_t bytes,
    u32_t flags, u32_t wmf, const struct vm_pt64_workspace *space)
{
    if (!pt || pt->state != PT64_VM_INACTIVE)
        return EBUSY;
    if ((va | bytes) % VM_PAGE_SIZE || !bytes ||
        (flags & ~(u32_t)PTF_ALLFLAGS) ||
        (wmf & ~(u32_t)(WMF_OVERWRITE | WMF_WRITEFLAGSONLY | WMF_FREE | WMF_VERIFY)))
        return EINVAL;
    /* Payload release is not a table operation. In particular VM self
     * unmap+free must wait for kernel/TLB lifetime support and external
     * frame ownership; fail closed rather than silently leak/free. */
    if (wmf & WMF_FREE)
        return ENOTSUP;
    size_t pages = bytes / VM_PAGE_SIZE;
    if (!flags) {
        if (phys != MAP_NONE || wmf != WMF_OVERWRITE)
            return EINVAL;
        return as_errno(vm_pt64_unmap_range(&pt->pt_tree, va, pages, 1));
    }
    if (!(flags & PTF_PRESENT) ||
        (flags & (PTF_WRITE | PTF_EXEC)) == (PTF_WRITE | PTF_EXEC) ||
        (flags & (PTF_USER | PTF_GLOBAL)) == (PTF_USER | PTF_GLOBAL))
        return EINVAL;
    unsigned prot = mapping_prot(flags);
    if (wmf == WMF_VERIFY)
        return verify_map(pt, va, phys, pages, prot);
    if (wmf == (WMF_OVERWRITE | WMF_WRITEFLAGSONLY))
        return as_errno(vm_pt64_protect_range(&pt->pt_tree, va, pages, prot));
    if (wmf != 0 && wmf != WMF_OVERWRITE)
        return EINVAL;
    if (phys == MAP_NONE)
        return EINVAL;
    return as_errno(vm_pt64_map_range(&pt->pt_tree, va, phys, pages, prot,
        wmf == WMF_OVERWRITE, space));
}

int
pt64_vm_check(const pt_t *pt, vir_bytes va, size_t bytes, int write)
{
    if (!pt || pt->state != PT64_VM_INACTIVE)
        return EBUSY;
    if ((va | bytes) % VM_PAGE_SIZE || !bytes || (write != 0 && write != 1))
        return EINVAL;
    return as_errno(vm_pt64_check_range(&pt->pt_tree, va, bytes / VM_PAGE_SIZE,
        write ? VM_PT64_WRITE : 0));
}
