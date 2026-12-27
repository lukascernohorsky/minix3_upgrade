#include "pt64_vm_arena.h"

static int
index_of(const struct pt64_vm_arena *a, uint64_t phys, size_t *i)
{
    if (phys < a->base || phys >= a->end ||
        (phys & (VM_PT64_PAGE_SIZE - 1)))
        return 0;
    *i = (size_t)((phys - a->base) / VM_PT64_PAGE_SIZE);
    return 1;
}

static uint64_t *
arena_resolve(void *opaque, uint64_t phys)
{
    const struct pt64_vm_arena *a = opaque;
    size_t i;
    if (!index_of(a, phys, &i) || !a->used[i])
        return NULL;
    return a->words + i * VM_PT64_ENTRIES;
}

static void
zero_page(uint64_t *words)
{
    for (size_t i = 0; i < VM_PT64_ENTRIES; ++i)
        ((volatile uint64_t *)words)[i] = 0;
}

static int
arena_alloc(void *opaque, struct vm_pt64_page *out)
{
    struct pt64_vm_arena *a = opaque;
    for (size_t i = 0; i < a->pages; ++i) {
        if (a->used[i])
            continue;
        struct vm_pt64_page page = {
            a->base + i * VM_PT64_PAGE_SIZE,
            a->words + i * VM_PT64_ENTRIES
        };
        zero_page(page.words);
        a->used[i] = 1;
        a->count++;
        *out = page;
        return 0;
    }
    return -1;
}

static void
arena_release(void *opaque, const struct vm_pt64_page *page)
{
    struct pt64_vm_arena *a = opaque;
    size_t i;
    if (!index_of(a, page->phys, &i) || !a->used[i] ||
        page->words != a->words + i * VM_PT64_ENTRIES)
        return;
    zero_page(page->words);
    a->used[i] = 0;
    a->count--;
}

/* Check half-open representable virtual intervals without pointer
 * comparison or overflowing pointer arithmetic. */
static int
overlap(uintptr_t a, size_t as, uintptr_t b, size_t bs)
{
    if (as > UINTPTR_MAX - a || bs > UINTPTR_MAX - b)
        return 1;
    return a < b + bs && b < a + as;
}

int
pt64_vm_arena_create(struct pt64_vm_arena *a, uint64_t base,
    unsigned phys_bits, uint64_t *words, size_t pages,
    unsigned char *used, size_t used_bytes)
{
    if (!a || a->pt.state != PT64_VM_EMPTY || a->pages || a->count ||
        !base || !words || !used || !pages || used_bytes < pages ||
        phys_bits < 32 || phys_bits > 52 ||
        ((base | (uintptr_t)words) & (VM_PT64_PAGE_SIZE - 1)) ||
        pages > SIZE_MAX / VM_PT64_PAGE_SIZE)
        return EINVAL;
    size_t bytes = pages * VM_PT64_PAGE_SIZE;
    uint64_t limit = UINT64_C(1) << phys_bits;
    if (base >= limit || bytes > limit - base ||
        overlap((uintptr_t)words, bytes, (uintptr_t)used, pages) ||
        overlap((uintptr_t)a, sizeof(*a), (uintptr_t)words, bytes) ||
        overlap((uintptr_t)a, sizeof(*a), (uintptr_t)used, pages))
        return EINVAL;
    a->base = base;
    a->end = base + bytes;
    a->words = words;
    a->used = used;
    a->pages = pages;
    for (size_t i = 0; i < pages; ++i)
        used[i] = 0;
    struct vm_pt64_page root;
    const struct vm_pt64_ops ops = { arena_alloc, arena_resolve, arena_release };
    if (arena_alloc(a, &root))
        return ENOMEM; /* nonempty new arena guarantees this cannot happen */
    int r = pt64_vm_prepare(&a->pt, root, phys_bits, &ops, a);
    if (r != OK) {
        arena_release(a, &root);
        *a = (struct pt64_vm_arena){ .count = 0 };
        return r;
    }
    /* Reject every frame of this reservation as a payload, including
     * those not allocated as tables yet. */
    a->pt.pt_tree.reserved_base = base;
    a->pt.pt_tree.reserved_end = a->end;
    return OK;
}

int
pt64_vm_arena_destroy_empty(struct pt64_vm_arena *a)
{
    if (!a || a->pt.state != PT64_VM_INACTIVE || a->count != 1)
        return EBUSY;
    struct vm_pt64_page root = a->pt.pt_tree.root;
    if (root.phys != a->base || arena_resolve(a, root.phys) != root.words)
        return EFAULT;
    for (size_t i = 0; i < VM_PT64_ENTRIES; ++i)
        if (root.words[i])
            return EBUSY;
    arena_release(a, &root);
    /* Caller can now release the complete original reservation. Empty
     * root only: payload frames must already have been detached/released. */
    *a = (struct pt64_vm_arena){ .count = 0 };
    return OK;
}
