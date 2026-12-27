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
    unsigned prot, int exact)
{
    if (pages - 1 > (UINT64_MAX - phys) / VM_PT64_PAGE_SIZE)
        return EINVAL;
    uint64_t last = phys + (uint64_t)(pages - 1) * VM_PT64_PAGE_SIZE;
    if ((phys | last) & ~pt->pt_tree.frame_mask)
        return EINVAL;
    unsigned required = exact ? prot : prot & ~(unsigned)VM_PT64_WRITE;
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
            (actual.prot | (exact ? 0u : (prot & VM_PT64_WRITE))) != prot)
            return EFAULT;
    }
    return OK;
}

int
pt64_vm_prepare_activation(pt_t *pt,
    const struct pt64_vm_activation_span *spans, size_t count,
    phys_bytes *root)
{
    if (!pt || pt->state != PT64_VM_INACTIVE)
        return EBUSY;
    if (!spans || !root || !count || count > PT64_VM_ACTIVATION_MAX_SPANS)
        return EINVAL;
    /* Require the initial service's executable and writable user regions
     * AND supervisor executable and writable regions. Additional RO data
     * (including descriptor tables) is allowed. No cache/global overrides
     * in this initial UP boot policy. */
    unsigned roles = 0;
    for (size_t i = 0; i < count; ++i) {
        const struct pt64_vm_activation_span *s = &spans[i];
        if (!s->bytes || (s->va | s->phys | s->bytes) % VM_PAGE_SIZE ||
            s->bytes / VM_PAGE_SIZE > PT64_VM_ACTIVATION_MAX_PAGES ||
            s->bytes - 1 > UINT64_MAX - s->va ||
            s->bytes - 1 > UINT64_MAX - s->phys ||
            s->phys == MAP_NONE)
            return EINVAL;
        unsigned role = 0;
        switch (s->flags) {
        case PTF_PRESENT | PTF_EXEC: role = 1u; break;
        case PTF_PRESENT | PTF_WRITE: role = 2u; break;
        case PTF_PRESENT | PTF_USER | PTF_EXEC: role = 4u; break;
        case PTF_PRESENT | PTF_USER | PTF_WRITE: role = 8u; break;
        case PTF_PRESENT:
        case PTF_PRESENT | PTF_USER: break;
        default: return EINVAL;
        }
        uint64_t last = s->va + s->bytes - 1;
        uint64_t phys_last = s->phys + s->bytes - 1;
        for (size_t j = 0; j < i; ++j) {
            uint64_t prior_last = spans[j].va + spans[j].bytes - 1;
            uint64_t prior_phys_last = spans[j].phys + spans[j].bytes - 1;
            /* No virtual overlap or physical alias across declared boot
             * regions, in particular no writable alias of executable text. */
            if ((s->va <= prior_last && spans[j].va <= last) ||
                (s->phys <= prior_phys_last && spans[j].phys <= phys_last))
                return EINVAL;
        }
        int r = verify_map(pt, s->va, s->phys, s->bytes / VM_PAGE_SIZE,
            mapping_prot(s->flags), 1);
        if (r != OK)
            return r;
        roles |= role;
    }
    if (roles != 15u)
        return EINVAL;
    /* The walker checked allocator ownership of the root and every
     * required path. Do not expose a root until all checks succeed. */
    *root = pt->pt_tree.root.phys;
    pt->state = PT64_VM_SEALED;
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
        return verify_map(pt, va, phys, pages, prot, 0);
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

int
pt64_vm_reserve_tables(pt_t *pt, vir_bytes start, vir_bytes end,
    int verify, const struct vm_pt64_workspace *space)
{
    if (!pt || pt->state!=PT64_VM_INACTIVE) return EBUSY;
    return as_errno(vm_pt64_reserve_tables(&pt->pt_tree,start,end,verify,space));
}
