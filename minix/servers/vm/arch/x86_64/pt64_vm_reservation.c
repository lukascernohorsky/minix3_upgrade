#include <minix/type.h>
#include <minix/const.h>
#include <machine/minix_bootinfo.h>
#include "vm.h"
#include "proto.h"
#include "pt64_vm_reservation.h"

_Static_assert(CLICK_SIZE == VM_PT64_PAGE_SIZE, "VM allocation unit");
static int
overlap(uintptr_t a, size_t as, uintptr_t b, size_t bs)
{
    if (as > UINTPTR_MAX - a || bs > UINTPTR_MAX - b)
        return 1;
    return a < b + bs && b < a + as;
}

int
pt64_vm_reservation_release(struct pt64_vm_reservation *r)
{
    if (!r || !r->pages)
        return EINVAL;
    if (r->arena.pt.state != PT64_VM_EMPTY) {
        int status = pt64_vm_arena_destroy_empty(&r->arena);
        if (status != OK)
            return status;
    }
    if (r->mapped) {
        int status = r->ops.unmap(r->opaque, r->alias, r->pages);
        if (status != OK)
            return status;
        r->mapped = 0;
    }
    free_mem(r->first, (phys_clicks)r->pages);
    *r = (struct pt64_vm_reservation){ .pages = 0 };
    return OK;
}

int
pt64_vm_reservation_create(struct pt64_vm_reservation *r, size_t pages,
    unsigned phys_bits, unsigned char *used, size_t used_bytes,
    const struct pt64_vm_reservation_ops *ops, void *opaque)
{
    const uint64_t limit = MINIX_AMD64_BOOT_ALLOC_LIMIT / VM_PT64_PAGE_SIZE;
    if (!r || r->pages || r->arena.pt.state != PT64_VM_EMPTY ||
        r->mapped || !pages || pages >= limit || !used ||
        used_bytes < pages || phys_bits < 32 || phys_bits > 52 ||
        !ops || !ops->map || !ops->unmap ||
        overlap((uintptr_t)r, sizeof(*r), (uintptr_t)used, pages))
        return EINVAL;
    /* alloc_mem owns the contiguous run in the actual VM bitmap until
     * explicit free_mem. No PAF_CLEAR: the arena zeros all table pages
     * before use, not via a second kernel mapping. */
    phys_clicks first = alloc_mem((phys_clicks)pages, PAF_CONTIG);
    if (first == NO_MEM)
        return ENOMEM;
    /* The existing allocator is restricted to the normalized low-memory
     * map. Never return an invalid address to free_mem. */
    if (!first || first >= limit || pages > limit - first)
        return EFAULT;
    r->first = first;
    r->pages = pages;
    r->ops = *ops;
    r->opaque = opaque;
    uint64_t *alias = NULL;
    int status = r->ops.map(opaque, CLICK2ABS(first), pages, &alias);
    if (status != OK) {
        (void)pt64_vm_reservation_release(r);
        return status;
    }
    r->mapped = 1;
    r->alias = alias;
    if (!alias || overlap((uintptr_t)r, sizeof(*r), (uintptr_t)alias,
        pages * VM_PT64_PAGE_SIZE)) {
        int cleanup = pt64_vm_reservation_release(r);
        return cleanup != OK ? cleanup : EINVAL;
    }
    status = pt64_vm_arena_create(&r->arena, CLICK2ABS(first), phys_bits,
        alias, pages, used, used_bytes);
    if (status != OK) {
        int cleanup = pt64_vm_reservation_release(r);
        return cleanup != OK ? cleanup : status;
    }
    return OK;
}
