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
reserved_frame(const struct vm_pt64 *pt, uint64_t phys)
{
    return (phys >= pt->reserved_base && phys < pt->reserved_end) ||
        pt->ops.resolve(pt->opaque, phys) != NULL;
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
        ((UINT64_C(1) << phys_bits) - 1) & ~(VM_PT64_PAGE_SIZE - 1), 0, 0 };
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
            if (reserved_frame(pt, entry & pt->frame_mask) ||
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

struct pt64_transaction {
    const struct vm_pt64_workspace *space;
    size_t undo_count, allocated_count;
    uint64_t payload_first, payload_last;
    int reservation_only;
};

/* At most four entry modifications per mapped leaf. The range caller
 * sized the journal before the first write. Store even newly allocated
 * table slots; during rollback all tables still exist.
 */
static void
write_entry(struct pt64_transaction *txn, uint64_t *slot, uint64_t value)
{
    if (*slot == value)
        return;
    if (txn)
        txn->space->undo[txn->undo_count++] =
            (struct vm_pt64_undo){slot, *slot};
    *slot = value;
}

static void
map_user_ancestors(struct pt64_transaction *txn, struct pt64_path *path)
{
    for (unsigned i = 0; i < PT64_LEVELS - 1; ++i)
        write_entry(txn, path->slot[i], *path->slot[i] | VM_PT64_PTE_U);
}

static enum vm_pt64_status
map_one(struct vm_pt64 *pt, uint64_t va, uint64_t phys, unsigned prot,
    int replace, int reserve, struct pt64_transaction *txn)
{
    if (!ready(pt) || !canonical_page(va) || (phys & ~pt->frame_mask) ||
        !valid_prot(prot) || ((prot & VM_PT64_USER) && (va >> 47) != 0) ||
        (!reserve && reserved_frame(pt, phys)))
        return VM_PT64_INVALID;
    struct pt64_path path;
    enum vm_pt64_status status = walk(pt, va, &path);
    if (status == VM_PT64_OK) {
        if (reserve) return VM_PT64_OK;
        if (!replace)
            return VM_PT64_EXISTS;
        uint64_t *leaf = path.slot[PT64_LEVELS - 1];
        uint64_t ad = (*leaf & pt->frame_mask) == phys ?
            *leaf & (VM_PT64_PTE_A | VM_PT64_PTE_D) : 0;
        write_entry(txn, leaf, phys | leaf_flags(prot) | ad);
        if (prot & VM_PT64_USER)
            map_user_ancestors(txn, &path);
        return VM_PT64_OK;
    }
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
        if (txn)
            for (size_t i = 0; i < txn->allocated_count; ++i)
                if (txn->space->allocated[i].phys == page.phys ||
                    txn->space->allocated[i].words == page.words) {
                    status = VM_PT64_CORRUPT;
                    goto rollback;
                }
        if (!owned_page(pt, &page)) {
            status = VM_PT64_CORRUPT;
            /* The allocator contract is broken. Only the allocator can
             * recover an unrecognized pair; do not free an unowned frame. */
            goto rollback;
        }
        if (txn && txn->reservation_only &&
            (page.phys<pt->reserved_base || page.phys>=pt->reserved_end)) {
            status=VM_PT64_CORRUPT;
            pt->ops.release(pt->opaque,&page);
            goto rollback;
        }
        if (!reserve && (page.phys == phys || (txn &&
            page.phys >= txn->payload_first && page.phys <= txn->payload_last))) {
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
    if (txn)
        for (unsigned i = old_count; i < path.count; ++i)
            txn->space->allocated[txn->allocated_count++] = path.page[i];
    if (!reserve)
        write_entry(txn, path.slot[PT64_LEVELS - 1], phys | leaf_flags(prot));
    /* Link from leaf to root. The first existing slot is changed only
     * after the complete newly owned chain is valid. */
    for (unsigned i = PT64_LEVELS - 1; i >= old_count; --i) {
        write_entry(txn, path.slot[i - 1],
            path.page[i].phys | VM_PT64_PTE_P | VM_PT64_PTE_W |
            ((prot & VM_PT64_USER) ? VM_PT64_PTE_U : 0));
    }
    if (prot & VM_PT64_USER)
        map_user_ancestors(txn, &path);
    return VM_PT64_OK;

rollback:
    while (path.count > old_count)
        pt->ops.release(pt->opaque, &path.page[--path.count]);
    return status;
}

enum vm_pt64_status
vm_pt64_map(struct vm_pt64 *pt, uint64_t va, uint64_t phys, unsigned prot)
{
    return map_one(pt, va, phys, prot, 0, 0, NULL);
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
    if (reserved_frame(pt, *leaf & pt->frame_mask))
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

static int
range_end(uint64_t start, size_t pages, uint64_t *end)
{
    if (!pages || (pages - 1) > (UINT64_MAX - start) / VM_PT64_PAGE_SIZE)
        return 0;
    *end = start + (uint64_t)(pages - 1) * VM_PT64_PAGE_SIZE;
    return 1;
}

static int
virtual_range(uint64_t va, size_t pages, uint64_t *last)
{
    return canonical_page(va) && range_end(va, pages, last) &&
        canonical_page(*last) && (va >> 47) == (*last >> 47);
}

static uint64_t
range_page(uint64_t first, size_t offset)
{
    return first + (uint64_t)offset * VM_PT64_PAGE_SIZE;
}

enum vm_pt64_status
vm_pt64_map_range(struct vm_pt64 *pt, uint64_t va, uint64_t phys,
    size_t pages, unsigned prot, int replace, const struct vm_pt64_workspace *space)
{
    uint64_t last, last_phys;
    if (!ready(pt) || !virtual_range(va, pages, &last) ||
        !range_end(phys, pages, &last_phys) || ((phys | last_phys) & ~pt->frame_mask) ||
        !valid_prot(prot) || ((prot & VM_PT64_USER) && (last >> 47) != 0) ||
        (replace != 0 && replace != 1) || !space)
        return VM_PT64_INVALID;
    if (!space->undo || !space->allocated ||
        pages > space->undo_capacity / VM_PT64_UNDO_PER_PAGE ||
        pages > space->allocated_capacity / VM_PT64_ALLOC_PER_PAGE)
        return VM_PT64_NOMEM;

    /* Reject conflicts/corruption across the complete requested range
     * before allocating. All source payload frames must be retained by
     * the caller, including ones not yet reached by map_one.
     */
    for (size_t i = 0; i < pages; ++i) {
        struct pt64_path path;
        if (reserved_frame(pt, range_page(phys, i)))
            return VM_PT64_INVALID;
        enum vm_pt64_status status = walk(pt, range_page(va, i), &path);
        if (status == VM_PT64_OK && !replace)
            return VM_PT64_EXISTS;
        if (status != VM_PT64_OK && status != VM_PT64_MISSING)
            return status;
    }

    struct pt64_transaction txn = {space, 0, 0, phys, last_phys, 0};
    for (size_t i = 0; i < pages; ++i) {
        enum vm_pt64_status status = map_one(pt, range_page(va, i),
            range_page(phys, i), prot, replace, 0, &txn);
        if (status == VM_PT64_OK)
            continue;
        while (txn.undo_count) {
            const struct vm_pt64_undo *undo = &space->undo[--txn.undo_count];
            *undo->slot = undo->before;
        }
        while (txn.allocated_count)
            pt->ops.release(pt->opaque, &space->allocated[--txn.allocated_count]);
        return status;
    }
    return VM_PT64_OK;
}

enum vm_pt64_status
vm_pt64_protect_range(struct vm_pt64 *pt, uint64_t va, size_t pages, unsigned prot)
{
    uint64_t last;
    if (!ready(pt) || !virtual_range(va, pages, &last) || !valid_prot(prot) ||
        ((prot & VM_PT64_USER) && (last >> 47) != 0))
        return VM_PT64_INVALID;
    for (size_t i = 0; i < pages; ++i) {
        struct pt64_path path;
        enum vm_pt64_status status = walk(pt, range_page(va, i), &path);
        if (status != VM_PT64_OK)
            return status;
    }
    /* No allocation or release, and the inactive tree is serialized.
     * All leaves and ancestors have been checked. */
    for (size_t i = 0; i < pages; ++i) {
        enum vm_pt64_status status = vm_pt64_protect(pt, range_page(va, i), prot);
        if (status != VM_PT64_OK)
            return status; /* allocator/tree contract violation */
    }
    return VM_PT64_OK;
}

enum vm_pt64_status
vm_pt64_unmap_range(struct vm_pt64 *pt, uint64_t va, size_t pages, int allow_missing)
{
    uint64_t last;
    if (!ready(pt) || !virtual_range(va, pages, &last) ||
        (allow_missing != 0 && allow_missing != 1))
        return VM_PT64_INVALID;
    for (size_t i = 0; i < pages; ++i) {
        struct pt64_path path;
        enum vm_pt64_status status = walk(pt, range_page(va, i), &path);
        if (status != VM_PT64_OK && !(allow_missing && status == VM_PT64_MISSING))
            return status;
    }
    for (size_t i = 0; i < pages; ++i) {
        struct vm_pt64_mapping old;
        enum vm_pt64_status status = vm_pt64_unmap(pt, range_page(va, i), &old);
        if (status != VM_PT64_OK && !(allow_missing && status == VM_PT64_MISSING))
            return status; /* allocator/tree contract violation */
    }
    return VM_PT64_OK;
}

enum vm_pt64_status
vm_pt64_check_range(const struct vm_pt64 *pt, uint64_t va, size_t pages,
    unsigned required)
{
    uint64_t last;
    if (!ready(pt) || !virtual_range(va, pages, &last) || !valid_prot(required))
        return VM_PT64_INVALID;
    for (size_t i = 0; i < pages; ++i) {
        struct vm_pt64_mapping mapping;
        enum vm_pt64_status status = vm_pt64_lookup(pt, range_page(va, i), &mapping);
        if (status != VM_PT64_OK)
            return status;
        if ((mapping.prot & required) != required)
            return VM_PT64_PROTECTION;
    }
    return VM_PT64_OK;
}

/* Each lowest-level table covers 2 MiB. Reserve only the hierarchy,
 * without touching an existing payload or granting access to a new one. */
enum vm_pt64_status
vm_pt64_reserve_tables(struct vm_pt64 *pt, uint64_t start, uint64_t end,
    int verify, const struct vm_pt64_workspace *space)
{
    const uint64_t span=VM_PT64_PAGE_SIZE*VM_PT64_ENTRIES;
    if (!ready(pt) || !start || end<=start ||
        ((start|end)&(VM_PT64_PAGE_SIZE-1)) || end>(UINT64_C(1)<<47) ||
        (verify!=0 && verify!=1))
        return VM_PT64_INVALID;
    uint64_t first=start/span, last=(end-1)/span;
    uint64_t regions=last-first+1;
    if (!space || !space->undo || !space->allocated ||
        regions>space->undo_capacity/VM_PT64_UNDO_PER_PAGE ||
        regions>space->allocated_capacity/VM_PT64_ALLOC_PER_PAGE)
        return VM_PT64_NOMEM;
    /* Check every affected table path before changing anything. */
    for (uint64_t i=first;i<=last;++i) {
        struct pt64_path path;
        uint64_t va=i==first?start:i*span;
        enum vm_pt64_status status=walk(pt,va,&path);
        if (status!=VM_PT64_OK && status!=VM_PT64_MISSING)
            return status;
        if (verify && path.count!=PT64_LEVELS) return VM_PT64_MISSING;
    }
    if (verify) return VM_PT64_OK;
    struct pt64_transaction txn={space,0,0,0,0,0};
    for (uint64_t i=first;i<=last;++i) {
        enum vm_pt64_status status=map_one(pt,i==first?start:i*span,
            0,0,1,1,&txn);
        if (status==VM_PT64_OK) continue;
        while (txn.undo_count) {
            const struct vm_pt64_undo *undo=&space->undo[--txn.undo_count];
            *undo->slot=undo->before;
        }
        while (txn.allocated_count)
            pt->ops.release(pt->opaque,&space->allocated[--txn.allocated_count]);
        return status;
    }
    return VM_PT64_OK;
}

/* Validate all owned descendants before releasing an empty hierarchy.
 * The caller supplies bounded scratch storage, not page-table memory.
 * A tree with any payload leaf is not empty and is left unchanged. */
static enum vm_pt64_status
collect_empty(const struct vm_pt64 *pt, const struct vm_pt64_page *page,
    unsigned depth, struct vm_pt64_page *pages, size_t capacity, size_t *count)
{
    if (!owned_page(pt,page)) return VM_PT64_CORRUPT;
    for (size_t i=0;i<*count;++i)
        if (pages[i].phys==page->phys || pages[i].words==page->words)
            return VM_PT64_CORRUPT;
    if (*count==capacity) return VM_PT64_NOMEM;
    pages[(*count)++]=*page;
    for (size_t i=0;i<VM_PT64_ENTRIES;++i) {
        uint64_t e=page->words[i];
        if (!e) continue;
        if (depth==PT64_LEVELS-1) return VM_PT64_EXISTS;
        if ((e & ~(pt->frame_mask|PT64_PARENT_FLAGS)) ||
            !(e&VM_PT64_PTE_P) || !(e&VM_PT64_PTE_W))
            return VM_PT64_CORRUPT;
        struct vm_pt64_page child={e&pt->frame_mask,
            pt->ops.resolve(pt->opaque,e&pt->frame_mask)};
        enum vm_pt64_status status=collect_empty(pt,&child,depth+1,
            pages,capacity,count);
        if (status!=VM_PT64_OK) return status;
    }
    return VM_PT64_OK;
}

enum vm_pt64_status
vm_pt64_release_empty_tables(struct vm_pt64 *pt, struct vm_pt64_page *pages,
    size_t capacity, size_t expected)
{
    if (!ready(pt) || !pages || !capacity || !expected || expected>capacity)
        return VM_PT64_INVALID;
    size_t count=0;
    enum vm_pt64_status status=collect_empty(pt,&pt->root,0,pages,capacity,&count);
    if (status!=VM_PT64_OK) return status;
    /* Refuse to destroy a root if the allocator reports other owned tables. */
    if (count!=expected) return VM_PT64_CORRUPT;
    /* The tree is private and inactive; disconnect all children before release. */
    for (size_t i=0;i<count;++i)
        for (size_t j=0;j<VM_PT64_ENTRIES;++j) pages[i].words[j]=0;
    while (count>1) pt->ops.release(pt->opaque,&pages[--count]);
    return VM_PT64_OK;
}

/* A complete, immutable inventory of a private user-only root is a
 * prerequisite to a kernel-owned admission snapshot. This does not
 * activate a root or transfer any frame. */
static enum vm_pt64_status
count_user_tree(const struct vm_pt64 *pt, const struct vm_pt64_page *page,
    unsigned depth, uint64_t prefix, struct vm_pt64_page *seen,
    size_t capacity, size_t *used, size_t maximum, size_t *leaves,
    struct vm_pt64_user_page *list)
{
    if (!owned_page(pt,page)) return VM_PT64_CORRUPT;
    for (size_t i=0;i<*used;++i)
        if (seen[i].phys==page->phys || seen[i].words==page->words)
            return VM_PT64_CORRUPT;
    if (*used==capacity) return VM_PT64_NOMEM;
    seen[(*used)++]=*page;
    for (size_t i=0;i<VM_PT64_ENTRIES;++i) {
        uint64_t e=page->words[i];
        if (!e) continue;
        if (depth==0 && i>=VM_PT64_ENTRIES/2) return VM_PT64_PROTECTION;
        uint64_t va=prefix|((uint64_t)i<<(39-9*depth));
        if (depth==PT64_LEVELS-1) {
            struct pt64_path path;
            enum vm_pt64_status status=walk(pt,va,&path);
            if (status!=VM_PT64_OK) return status;
            if (!(e&VM_PT64_PTE_U)) return VM_PT64_PROTECTION;
            if (*leaves==maximum) return VM_PT64_NOMEM;
            if (list) list[*leaves]=(struct vm_pt64_user_page){
                va,e&pt->frame_mask,leaf_prot(e)};
            ++*leaves;
            continue;
        }
        if ((e&~(pt->frame_mask|PT64_PARENT_FLAGS)) ||
            !(e&VM_PT64_PTE_P) || !(e&VM_PT64_PTE_W))
            return VM_PT64_CORRUPT;
        struct vm_pt64_page child={e&pt->frame_mask,
            pt->ops.resolve(pt->opaque,e&pt->frame_mask)};
        enum vm_pt64_status status=count_user_tree(pt,&child,depth+1,va,
            seen,capacity,used,maximum,leaves,list);
        if (status!=VM_PT64_OK) return status;
    }
    return VM_PT64_OK;
}

enum vm_pt64_status
vm_pt64_count_user_pages(const struct vm_pt64 *pt, struct vm_pt64_page *seen,
    size_t capacity, size_t expected_tables, size_t maximum, size_t *out)
{
    if (!ready(pt) || !seen || !capacity || !expected_tables ||
        expected_tables>capacity || !maximum || !out)
        return VM_PT64_INVALID;
    size_t used=0, leaves=0;
    enum vm_pt64_status status=count_user_tree(pt,&pt->root,0,0,
        seen,capacity,&used,maximum,&leaves,NULL);
    if (status!=VM_PT64_OK) return status;
    if (used!=expected_tables) return VM_PT64_CORRUPT;
    *out=leaves;
    return VM_PT64_OK;
}

enum vm_pt64_status
vm_pt64_snapshot_user(const struct vm_pt64 *pt, struct vm_pt64_page *seen,
    size_t table_capacity, size_t expected_tables,
    struct vm_pt64_user_page *list, size_t capacity, size_t *out)
{
    size_t count;
    if (!list || !out) return VM_PT64_INVALID;
    enum vm_pt64_status status=vm_pt64_count_user_pages(pt,seen,
        table_capacity,expected_tables,capacity,&count);
    if (status!=VM_PT64_OK) return status;
    size_t used=0, leaves=0;
    status=count_user_tree(pt,&pt->root,0,0,seen,table_capacity,&used,
        capacity,&leaves,list);
    if (status!=VM_PT64_OK) return status;
    if (used!=expected_tables || leaves!=count) return VM_PT64_CORRUPT;
    *out=leaves;
    return VM_PT64_OK;
}

/* Insert an already retained, canonical user manifest into a disjoint
 * inactive destination arena. The reservation must cover every table
 * allocation; the caller owns all payload references throughout. */
static enum vm_pt64_status
apply_user_pages(struct vm_pt64 *pt,
    const struct vm_pt64_user_page *list, size_t count, int replace,
    const struct vm_pt64_workspace *space)
{
    if (!ready(pt) || !list || !count || !space ||
        !pt->reserved_base || pt->reserved_end<=pt->reserved_base ||
        ((pt->reserved_base|pt->reserved_end)&(VM_PT64_PAGE_SIZE-1)) ||
        pt->root.phys<pt->reserved_base || pt->root.phys>=pt->reserved_end)
        return VM_PT64_INVALID;
    if (!space->undo || !space->allocated ||
        count>space->undo_capacity/VM_PT64_UNDO_PER_PAGE ||
        count>space->allocated_capacity/VM_PT64_ALLOC_PER_PAGE)
        return VM_PT64_NOMEM;
    for (size_t i=0;i<count;++i) {
        const struct vm_pt64_user_page *p=&list[i];
        struct pt64_path path;
        if (!p->va || !canonical_page(p->va) || p->va>>47 ||
            !p->phys || (p->phys&~pt->frame_mask) ||
            !(p->prot&VM_PT64_USER) || !valid_prot(p->prot) ||
            reserved_frame(pt,p->phys) || (i && list[i-1].va>=p->va))
            return VM_PT64_INVALID;
        enum vm_pt64_status status=walk(pt,p->va,&path);
        if (status==VM_PT64_OK && !replace) return VM_PT64_EXISTS;
        if (status==VM_PT64_OK &&
            !(*path.slot[PT64_LEVELS-1]&VM_PT64_PTE_U)) return VM_PT64_PROTECTION;
        if (status!=VM_PT64_OK && status!=VM_PT64_MISSING) return status;
    }
    /* The complete disjoint table reservation excludes every supplied
     * frame. Non-contiguous payloads cannot be represented by a single
     * physical interval. The allocator contract still applies. */
    struct pt64_transaction txn={space,0,0,0,0,1};
    for (size_t i=0;i<count;++i) {
        const struct vm_pt64_user_page *p=&list[i];
        enum vm_pt64_status status=map_one(pt,p->va,p->phys,p->prot,replace,0,&txn);
        if (status==VM_PT64_OK) continue;
        while (txn.undo_count) {
            const struct vm_pt64_undo *undo=&space->undo[--txn.undo_count];
            *undo->slot=undo->before;
        }
        while (txn.allocated_count)
            pt->ops.release(pt->opaque,&space->allocated[--txn.allocated_count]);
        return status;
    }
    return VM_PT64_OK;
}

enum vm_pt64_status
vm_pt64_insert_user_pages(struct vm_pt64 *pt,
    const struct vm_pt64_user_page *list, size_t count,
    const struct vm_pt64_workspace *space)
{
    return apply_user_pages(pt,list,count,0,space);
}

enum vm_pt64_status
vm_pt64_replace_user_pages(struct vm_pt64 *pt,
    const struct vm_pt64_user_page *list, size_t count,
    const struct vm_pt64_workspace *space)
{
    return apply_user_pages(pt,list,count,1,space);
}
