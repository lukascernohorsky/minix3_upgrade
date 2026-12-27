#include "pt64_core.h"

#define PT64_LEVELS 4u
#define PT64_PROT_MASK (VM_PT64_WRITE | VM_PT64_EXEC | VM_PT64_USER | \
    VM_PT64_GLOBAL | VM_PT64_NOCACHE | VM_PT64_WRITETHROUGH)
#define PT64_PARENT_FLAGS (VM_PT64_PTE_P | VM_PT64_PTE_W | VM_PT64_PTE_U | VM_PT64_PTE_A)
#define PT64_LEAF_FLAGS (PT64_PARENT_FLAGS | VM_PT64_PTE_PWT | VM_PT64_PTE_PCD | \
    VM_PT64_PTE_D | VM_PT64_PTE_G | VM_PT64_PTE_NX)

struct pt64_path {
    struct vm_pt64_page page[PT64_LEVELS];
    uint64_t *slot[PT64_LEVELS];
    unsigned count;
};

static int
canonical_page(uint64_t va)
{
    uint64_t high = va >> 47;
    return !(va & (VM_PT64_PAGE_SIZE - 1)) &&
        (high == 0 || high == UINT64_C(0x1ffff));
}

static unsigned
page_index(uint64_t va, unsigned depth)
{
    return (unsigned)((va >> (39 - 9 * depth)) & (VM_PT64_ENTRIES - 1));
}

static int
valid_prot(unsigned prot)
{
    return !(prot & ~(unsigned)PT64_PROT_MASK) &&
        (prot & (VM_PT64_WRITE | VM_PT64_EXEC)) != (VM_PT64_WRITE | VM_PT64_EXEC) &&
        (prot & (VM_PT64_USER | VM_PT64_GLOBAL)) != (VM_PT64_USER | VM_PT64_GLOBAL);
}

static uint64_t
leaf_flags(unsigned prot)
{
    uint64_t flags = VM_PT64_PTE_P;
    if (prot & VM_PT64_WRITE) flags |= VM_PT64_PTE_W;
    if (!(prot & VM_PT64_EXEC)) flags |= VM_PT64_PTE_NX;
    if (prot & VM_PT64_USER) flags |= VM_PT64_PTE_U;
    if (prot & VM_PT64_GLOBAL) flags |= VM_PT64_PTE_G;
    if (prot & VM_PT64_NOCACHE) flags |= VM_PT64_PTE_PCD;
    if (prot & VM_PT64_WRITETHROUGH) flags |= VM_PT64_PTE_PWT;
    return flags;
}

static unsigned
leaf_prot(uint64_t entry)
{
    unsigned prot = 0;
    if (entry & VM_PT64_PTE_W) prot |= VM_PT64_WRITE;
    if (!(entry & VM_PT64_PTE_NX)) prot |= VM_PT64_EXEC;
    if (entry & VM_PT64_PTE_U) prot |= VM_PT64_USER;
    if (entry & VM_PT64_PTE_G) prot |= VM_PT64_GLOBAL;
    if (entry & VM_PT64_PTE_PCD) prot |= VM_PT64_NOCACHE;
    if (entry & VM_PT64_PTE_PWT) prot |= VM_PT64_WRITETHROUGH;
    return prot;
}

static int
empty_page(const uint64_t *words)
{
    for (unsigned i = 0; i < VM_PT64_ENTRIES; ++i)
        if (words[i] != 0) return 0;
    return 1;
}

static int
owned_page(const struct vm_pt64 *pt, const struct vm_pt64_page *page)
{
    return page->phys != 0 && !(page->phys & ~pt->frame_mask) &&
        page->words && !((uintptr_t)page->words & (VM_PT64_PAGE_SIZE - 1)) &&
        pt->ops.resolve(pt->opaque, page->phys) == page->words;
}

static int
distinct_page(const struct pt64_path *path, const struct vm_pt64_page *page)
{
    for (unsigned i = 0; i < path->count; ++i)
        if (path->page[i].phys == page->phys || path->page[i].words == page->words)
            return 0;
    return 1;
}

static int
ready(const struct vm_pt64 *pt)
{
    return pt && pt->ops.alloc && pt->ops.resolve && pt->ops.release &&
        pt->frame_mask && owned_page(pt, &pt->root);
}

enum vm_pt64_status
vm_pt64_init(struct vm_pt64 *pt, struct vm_pt64_page root,
    unsigned phys_bits, const struct vm_pt64_ops *ops, void *opaque)
{
    if (!pt || !ops || !ops->alloc || !ops->resolve || !ops->release ||
        phys_bits <= 12 || phys_bits > 52)
        return VM_PT64_INVALID;
    struct vm_pt64 candidate = { root, *ops, opaque,
        ((UINT64_C(1) << phys_bits) - 1) & ~(VM_PT64_PAGE_SIZE - 1) };
    if (!owned_page(&candidate, &root) || !empty_page(root.words))
        return VM_PT64_INVALID;
    *pt = candidate;
    return VM_PT64_OK;
}

/* Return at the first missing slot (including a missing leaf).
 * Nonzero nonpresent entries, large pages, reserved bits, cycles and
 * foreign frames are rejected instead of treating them as empty. */
static enum vm_pt64_status
walk(const struct vm_pt64 *pt, uint64_t va, struct pt64_path *path)
{
    path->page[0] = pt->root;
    path->count = 1;
    for (unsigned depth = 0; depth < PT64_LEVELS; ++depth) {
        uint64_t *slot = &path->page[depth].words[page_index(va, depth)];
        uint64_t entry = *slot;
        path->slot[depth] = slot;
        if (!entry)
            return VM_PT64_MISSING;
        if (!(entry & VM_PT64_PTE_P))
            return VM_PT64_CORRUPT;
        if (depth == PT64_LEVELS - 1) {
            if ((entry & ~(pt->frame_mask | PT64_LEAF_FLAGS)) ||
                !valid_prot(leaf_prot(entry)))
                return VM_PT64_CORRUPT;
            if (pt->ops.resolve(pt->opaque, entry & pt->frame_mask) ||
                ((entry & VM_PT64_PTE_U) && (va >> 47) != 0))
                return VM_PT64_CORRUPT;
            if (entry & VM_PT64_PTE_U)
                for (unsigned i = 0; i < depth; ++i)
                    if (!(*path->slot[i] & VM_PT64_PTE_U))
                        return VM_PT64_CORRUPT;
            return VM_PT64_OK;
        }
        if ((entry & ~(pt->frame_mask | PT64_PARENT_FLAGS)) ||
            !(entry & VM_PT64_PTE_W))
            return VM_PT64_CORRUPT;
        struct vm_pt64_page next = { entry & pt->frame_mask, NULL };
        next.words = pt->ops.resolve(pt->opaque, next.phys);
        if (!owned_page(pt, &next) || !distinct_page(path, &next))
            return VM_PT64_CORRUPT;
        path->page[path->count++] = next;
    }
    return VM_PT64_CORRUPT;
}

static void
user_ancestors(struct pt64_path *path)
{
    for (unsigned i = 0; i < PT64_LEVELS - 1; ++i)
        *path->slot[i] |= VM_PT64_PTE_U;
}

enum vm_pt64_status
vm_pt64_map(struct vm_pt64 *pt, uint64_t va, uint64_t phys, unsigned prot)
{
    if (!ready(pt) || !canonical_page(va) || (phys & ~pt->frame_mask) ||
        !valid_prot(prot) || ((prot & VM_PT64_USER) && (va >> 47) != 0) ||
        pt->ops.resolve(pt->opaque, phys))
        return VM_PT64_INVALID;
    struct pt64_path path;
    enum vm_pt64_status status = walk(pt, va, &path);
    if (status == VM_PT64_OK)
        return VM_PT64_EXISTS;
    if (status != VM_PT64_MISSING)
        return status;

    /* Stage any missing intermediate pages offline. No existing entry
     * is changed until all allocations and ownership checks succeed. */
    unsigned old_count = path.count;
    while (path.count < PT64_LEVELS) {
        struct vm_pt64_page page = { 0, NULL };
        if (pt->ops.alloc(pt->opaque, &page) != 0) {
            status = VM_PT64_NOMEM;
            goto rollback;
        }
        /* A malformed allocator result is a contract error. Never
         * release a frame aliasing a page in the existing or staged path. */
        if (!distinct_page(&path, &page)) {
            status = VM_PT64_CORRUPT;
            goto rollback;
        }
        if (!owned_page(pt, &page)) {
            status = VM_PT64_CORRUPT;
            /* The allocator contract is broken. Only the allocator can
             * recover an unrecognized pair; do not free an unowned frame. */
            goto rollback;
        }
        if (page.phys == phys) {
            status = VM_PT64_CORRUPT;
            pt->ops.release(pt->opaque, &page);
            goto rollback;
        }
        for (unsigned i = 0; i < VM_PT64_ENTRIES; ++i)
            ((volatile uint64_t *)page.words)[i] = 0;
        unsigned depth = path.count;
        path.page[depth] = page;
        path.slot[depth] = &page.words[page_index(va, depth)];
        ++path.count;
    }
    *path.slot[PT64_LEVELS - 1] = phys | leaf_flags(prot);
    /* Link from leaf to root. The first existing slot is changed only
     * after the complete newly owned chain is valid. */
    for (unsigned i = PT64_LEVELS - 1; i >= old_count; --i) {
        *path.slot[i - 1] = path.page[i].phys | VM_PT64_PTE_P | VM_PT64_PTE_W |
            ((prot & VM_PT64_USER) ? VM_PT64_PTE_U : 0);
    }
    if (prot & VM_PT64_USER)
        user_ancestors(&path);
    return VM_PT64_OK;

rollback:
    while (path.count > old_count)
        pt->ops.release(pt->opaque, &path.page[--path.count]);
    return status;
}

enum vm_pt64_status
vm_pt64_lookup(const struct vm_pt64 *pt, uint64_t va, struct vm_pt64_mapping *out)
{
    if (!ready(pt) || !canonical_page(va) || !out)
        return VM_PT64_INVALID;
    struct pt64_path path;
    enum vm_pt64_status status = walk(pt, va, &path);
    if (status != VM_PT64_OK)
        return status;
    uint64_t entry = *path.slot[PT64_LEVELS - 1];
    struct vm_pt64_mapping mapping = { entry & pt->frame_mask, leaf_prot(entry) };
    *out = mapping;
    return VM_PT64_OK;
}

enum vm_pt64_status
vm_pt64_protect(struct vm_pt64 *pt, uint64_t va, unsigned prot)
{
    if (!ready(pt) || !canonical_page(va) || !valid_prot(prot) ||
        ((prot & VM_PT64_USER) && (va >> 47) != 0))
        return VM_PT64_INVALID;
    struct pt64_path path;
    enum vm_pt64_status status = walk(pt, va, &path);
    if (status != VM_PT64_OK)
        return status;
    uint64_t *leaf = path.slot[PT64_LEVELS - 1];
    if (pt->ops.resolve(pt->opaque, *leaf & pt->frame_mask))
        return VM_PT64_INVALID;
    *leaf = (*leaf & (pt->frame_mask | VM_PT64_PTE_A | VM_PT64_PTE_D)) |
        leaf_flags(prot);
    if (prot & VM_PT64_USER)
        user_ancestors(&path);
    return VM_PT64_OK;
}

enum vm_pt64_status
vm_pt64_unmap(struct vm_pt64 *pt, uint64_t va, struct vm_pt64_mapping *out)
{
    if (!ready(pt) || !canonical_page(va) || !out)
        return VM_PT64_INVALID;
    struct pt64_path path;
    enum vm_pt64_status status = walk(pt, va, &path);
    if (status != VM_PT64_OK)
        return status;
    uint64_t *leaf = path.slot[PT64_LEVELS - 1];
    struct vm_pt64_mapping mapping = { *leaf & pt->frame_mask, leaf_prot(*leaf) };
    *leaf = 0;
    for (unsigned i = PT64_LEVELS - 1; i > 0; --i) {
        if (!empty_page(path.page[i].words))
            break;
        *path.slot[i - 1] = 0;
        pt->ops.release(pt->opaque, &path.page[i]);
    }
    *out = mapping;
    return VM_PT64_OK;
}
