#include "pt64_core.h"
#include <assert.h>
#include <stdio.h>
#include <string.h>

#define POOL_SIZE 48u
#define HIGH_PHYS UINT64_C(0x100000000)
#define PHYS_MASK UINT64_C(0x0000fffffffff000)
#define LOW_VA UINT64_C(0x100000000)
#define HIGH_VA UINT64_C(0xffff800000001000)
struct pool {
    _Alignas(4096) uint64_t page[POOL_SIZE][VM_PT64_ENTRIES];
    unsigned used[POOL_SIZE];
    unsigned active;
    unsigned alloc_calls;
    unsigned release_calls;
    int fail_after;
    int alias_root;
};
static struct pool pool;
static struct vm_pt64 pt;

static uint64_t
frame(unsigned i)
{
    return HIGH_PHYS + (uint64_t)i * VM_PT64_PAGE_SIZE;
}

static uint64_t *
resolve(void *opaque, uint64_t phys)
{
    struct pool *p = opaque;
    if (phys < HIGH_PHYS || (phys - HIGH_PHYS) % VM_PT64_PAGE_SIZE ||
        (phys - HIGH_PHYS) / VM_PT64_PAGE_SIZE >= POOL_SIZE)
        return NULL;
    unsigned i = (unsigned)((phys - HIGH_PHYS) / VM_PT64_PAGE_SIZE);
    return p->used[i] ? p->page[i] : NULL;
}

static int
allocate(void *opaque, struct vm_pt64_page *page)
{
    struct pool *p = opaque;
    ++p->alloc_calls;
    if (p->alias_root) {
        *page = (struct vm_pt64_page){ frame(0), p->page[0] };
        return 0;
    }
    if (p->fail_after == 0) return -1;
    if (p->fail_after > 0) --p->fail_after;
    for (unsigned i = 0; i < POOL_SIZE; ++i) {
        if (p->used[i]) continue;
        p->used[i] = 1;
        ++p->active;
        /* Deliberately dirty the uninitialized allocator output. */
        memset(p->page[i], 0xa5, sizeof(p->page[i]));
        *page = (struct vm_pt64_page){ frame(i), p->page[i] };
        return 0;
    }
    return -1;
}

static void
release(void *opaque, const struct vm_pt64_page *page)
{
    struct pool *p = opaque;
    assert(resolve(p, page->phys) == page->words);
    unsigned i = (unsigned)((page->phys - HIGH_PHYS) / VM_PT64_PAGE_SIZE);
    assert(i != 0 && p->used[i]);
    p->used[i] = 0;
    --p->active;
    ++p->release_calls;
    memset(p->page[i], 0x5a, sizeof(p->page[i]));
}

static void
reset(void)
{
    memset(&pool, 0, sizeof(pool));
    pool.used[0] = 1;
    pool.active = 1;
    pool.fail_after = -1;
    const struct vm_pt64_ops ops = { allocate, resolve, release };
    struct vm_pt64_page root = { frame(0), pool.page[0] };
    assert(vm_pt64_init(&pt, root, 48, &ops, &pool) == VM_PT64_OK);
}

static uint64_t *
entry_at(uint64_t va, unsigned level)
{
    uint64_t *table = pool.page[0];
    for (unsigned n = 4; n >= level; --n) {
        uint64_t *slot = &table[(va >> (12 + 9 * (n - 1))) & 511u];
        if (n == level) return slot;
        assert(*slot & VM_PT64_PTE_P);
        table = resolve(&pool, *slot & PHYS_MASK);
        assert(table);
    }
    assert(0);
    return NULL;
}

static void
expect_mapping(uint64_t va, uint64_t phys, unsigned prot)
{
    struct vm_pt64_mapping m = { 0, 0 };
    assert(vm_pt64_lookup(&pt, va, &m) == VM_PT64_OK);
    assert(m.phys == phys && m.prot == prot);
}

static void
expect_missing(uint64_t va)
{
    struct vm_pt64_mapping m = { UINT64_C(0xdeadbeef), 0x1234u };
    assert(vm_pt64_lookup(&pt, va, &m) == VM_PT64_MISSING);
    assert(m.phys == UINT64_C(0xdeadbeef) && m.prot == 0x1234u);
}

static void
check_root_empty(void)
{
    for (unsigned i = 0; i < VM_PT64_ENTRIES; ++i)
        assert(pool.page[0][i] == 0);
    assert(pool.active == 1);
}

static struct vm_pt64_undo undo[8 * VM_PT64_UNDO_PER_PAGE];
static struct vm_pt64_page allocated[8 * VM_PT64_ALLOC_PER_PAGE];
static const struct vm_pt64_workspace workspace = {
    undo, sizeof(undo) / sizeof(undo[0]),
    allocated, sizeof(allocated) / sizeof(allocated[0])
};
static uint64_t snapshot[POOL_SIZE][VM_PT64_ENTRIES];
static unsigned snapshot_used[POOL_SIZE], snapshot_active;

static void
save_tree(void)
{
    memcpy(snapshot, pool.page, sizeof(snapshot));
    memcpy(snapshot_used, pool.used, sizeof(snapshot_used));
    snapshot_active = pool.active;
}

static void
assert_unchanged(void)
{
    assert(pool.active == snapshot_active);
    assert(!memcmp(pool.used, snapshot_used, sizeof(snapshot_used)));
    for (unsigned i = 0; i < POOL_SIZE; ++i)
        if (pool.used[i])
            assert(!memcmp(pool.page[i], snapshot[i], sizeof(pool.page[i])));
}

static void
test_ranges(uint64_t first)
{
    const uint64_t page = VM_PT64_PAGE_SIZE;
    const uint64_t boundaries[] = {
        UINT64_C(1) << 21, UINT64_C(1) << 30, UINT64_C(1) << 39
    };
    for (unsigned b = 0; b < sizeof(boundaries) / sizeof(boundaries[0]); ++b) {
        uint64_t start = boundaries[b] - 2 * page;
        reset();
        assert(vm_pt64_map_range(&pt, start, first, 4,
            VM_PT64_USER | VM_PT64_EXEC, 0, &workspace) == VM_PT64_OK);
        for (unsigned i = 0; i < 4; ++i)
            expect_mapping(start + (uint64_t)i * page,
                first + (uint64_t)i * page, VM_PT64_USER | VM_PT64_EXEC);
        assert(vm_pt64_check_range(&pt, start, 4,
            VM_PT64_USER | VM_PT64_EXEC) == VM_PT64_OK);
        assert(vm_pt64_check_range(&pt, start, 4,
            VM_PT64_WRITE) == VM_PT64_PROTECTION);
        assert(vm_pt64_protect_range(&pt, start, 4,
            VM_PT64_USER | VM_PT64_WRITE) == VM_PT64_OK);
        assert(vm_pt64_check_range(&pt, start, 4,
            VM_PT64_USER | VM_PT64_WRITE) == VM_PT64_OK);
        assert(vm_pt64_unmap_range(&pt, start, 4, 0) == VM_PT64_OK);
        check_root_empty();
    }
    puts("PASS: contiguous ranges cross 2MiB, 1GiB and 512GiB table boundaries");

    /* A later allocation fails after changing an earlier existing leaf
     * and promoting U/S ancestors. Verify every owned word, not just
     * lookup results. Cross a 512GiB boundary requiring three new tables. */
    const uint64_t start = (UINT64_C(1) << 39) - 2 * page;
    unsigned needed;
    reset();
    assert(vm_pt64_map(&pt, start, first, VM_PT64_WRITE) == VM_PT64_OK);
    unsigned before_calls = pool.alloc_calls;
    assert(vm_pt64_map_range(&pt, start, first + 16 * page, 4,
        VM_PT64_USER | VM_PT64_EXEC, 1, &workspace) == VM_PT64_OK);
    needed = pool.alloc_calls - before_calls;
    assert(needed == 3);
    assert(vm_pt64_unmap_range(&pt, start, 4, 0) == VM_PT64_OK);
    for (unsigned fail = 0; fail < needed; ++fail) {
        reset();
        assert(vm_pt64_map(&pt, start, first, VM_PT64_WRITE) == VM_PT64_OK);
        *entry_at(start, 1) |= VM_PT64_PTE_A | VM_PT64_PTE_D;
        save_tree();
        pool.fail_after = (int)fail;
        assert(vm_pt64_map_range(&pt, start, first + 16 * page, 4,
            VM_PT64_USER | VM_PT64_EXEC, 1, &workspace) == VM_PT64_NOMEM);
        assert_unchanged();
        expect_mapping(start, first, VM_PT64_WRITE);
        for (unsigned i = 1; i < 4; ++i)
            expect_missing(start + (uint64_t)i * page);
    }
    puts("PASS: every later range allocation failure restores exact original frame, A/D and ancestor words");

    reset();
    assert(vm_pt64_map_range(&pt, start, first, 4,
        VM_PT64_USER | VM_PT64_WRITE, 0, &workspace) == VM_PT64_OK);
    needed = pool.alloc_calls;
    assert(needed == 6);
    assert(vm_pt64_unmap_range(&pt, start, 4, 0) == VM_PT64_OK);
    for (unsigned fail = 0; fail < needed; ++fail) {
        reset();
        save_tree();
        pool.fail_after = (int)fail;
        assert(vm_pt64_map_range(&pt, start, first, 4,
            VM_PT64_USER | VM_PT64_WRITE, 0, &workspace) == VM_PT64_NOMEM);
        assert_unchanged();
        check_root_empty();
    }
    puts("PASS: multi-subtree transaction releases every previously committed new table on failure");

    reset();
    assert(vm_pt64_map(&pt, start + page, first + page, VM_PT64_WRITE) == VM_PT64_OK);
    save_tree();
    before_calls = pool.alloc_calls;
    assert(vm_pt64_map_range(&pt, start, first, 4, VM_PT64_USER, 0,
        &workspace) == VM_PT64_EXISTS);
    assert(pool.alloc_calls == before_calls);
    assert_unchanged();
    struct vm_pt64_workspace short_space = workspace;
    short_space.undo_capacity = 15;
    assert(vm_pt64_map_range(&pt, start, first, 4, VM_PT64_USER, 1,
        &short_space) == VM_PT64_NOMEM);
    short_space = workspace;
    short_space.allocated_capacity = 11;
    assert(vm_pt64_map_range(&pt, start, first, 4, VM_PT64_USER, 1,
        &short_space) == VM_PT64_NOMEM);
    assert(vm_pt64_map_range(&pt, UINT64_C(0x00007ffffffff000), first, 2,
        VM_PT64_USER, 0, &workspace) == VM_PT64_INVALID);
    assert(vm_pt64_map_range(&pt, UINT64_C(0xfffffffffffff000), first, 2,
        0, 0, &workspace) == VM_PT64_INVALID);
    assert(vm_pt64_map_range(&pt, start, PHYS_MASK, 2, 0, 0,
        &workspace) == VM_PT64_INVALID);
    assert(vm_pt64_map_range(&pt, start, first, SIZE_MAX, 0, 0,
        &workspace) == VM_PT64_INVALID);
    assert(vm_pt64_map_range(&pt, start, first, 0, 0, 0,
        &workspace) == VM_PT64_INVALID);
    assert(vm_pt64_map_range(&pt, start, first, 4,
        VM_PT64_USER | VM_PT64_GLOBAL, 1, &workspace) == VM_PT64_INVALID);
    assert(vm_pt64_map_range(&pt, start, first, 4, VM_PT64_USER, 2,
        &workspace) == VM_PT64_INVALID);
    assert(pool.alloc_calls == before_calls);
    assert_unchanged();
    puts("PASS: conflicts, undersized journal and invalid range arithmetic change no table words");

    /* Protect and strict unmap must not partially touch a range with a
     * missing or corrupted later leaf. Lenient unmap tolerates holes. */
    assert(vm_pt64_protect_range(&pt, start + page, 2,
        VM_PT64_USER | VM_PT64_EXEC) == VM_PT64_MISSING);
    assert(vm_pt64_unmap_range(&pt, start + page, 2, 0) == VM_PT64_MISSING);
    assert_unchanged();
    assert(vm_pt64_map_range(&pt, start, first, 4, VM_PT64_WRITE, 1,
        &workspace) == VM_PT64_OK);
    *entry_at(start, 1) |= VM_PT64_PTE_A | VM_PT64_PTE_D;
    assert(vm_pt64_map_range(&pt, start, first, 1,
        VM_PT64_USER, 1, &workspace) == VM_PT64_OK);
    assert((*entry_at(start, 1) & (VM_PT64_PTE_A | VM_PT64_PTE_D)) ==
        (VM_PT64_PTE_A | VM_PT64_PTE_D));
    assert(vm_pt64_map_range(&pt, start, first + 8 * page, 1,
        VM_PT64_USER, 1, &workspace) == VM_PT64_OK);
    assert(!(*entry_at(start, 1) & (VM_PT64_PTE_A | VM_PT64_PTE_D)));
    uint64_t *bad = entry_at(start + 3 * page, 1);
    uint64_t good = *bad;
    *bad |= UINT64_C(0x80);
    save_tree();
    assert(vm_pt64_protect_range(&pt, start, 4, VM_PT64_USER) == VM_PT64_CORRUPT);
    assert(vm_pt64_unmap_range(&pt, start, 4, 1) == VM_PT64_CORRUPT);
    assert_unchanged();
    *bad = good;
    struct vm_pt64_mapping old;
    assert(vm_pt64_unmap(&pt, start + page, &old) == VM_PT64_OK);
    assert(vm_pt64_unmap_range(&pt, start, 4, 1) == VM_PT64_OK);
    check_root_empty();
    puts("PASS: update preflight is all-or-nothing, replacement A/D semantics and lenient clear");
}

static void
test_table_reservation(uint64_t payload)
{
    struct vm_pt64_page scratch[POOL_SIZE];
    uint64_t start=LOW_VA+UINT64_C(0x1ff000), end=start+UINT64_C(0x2000);
    reset();
    assert(vm_pt64_reserve_tables(&pt,start,end,1,&workspace)==VM_PT64_MISSING);
    assert(vm_pt64_reserve_tables(&pt,start,end,0,&workspace)==VM_PT64_OK);
    assert(pool.active==5);
    expect_missing(start); expect_missing(start+VM_PT64_PAGE_SIZE);
    unsigned calls=pool.alloc_calls;
    assert(vm_pt64_reserve_tables(&pt,start,end,1,&workspace)==VM_PT64_OK);
    assert(vm_pt64_reserve_tables(&pt,start,end,0,&workspace)==VM_PT64_OK);
    assert(pool.alloc_calls==calls);
    assert(vm_pt64_map(&pt,start,payload,VM_PT64_USER|VM_PT64_WRITE)==VM_PT64_OK);
    assert(pool.alloc_calls==calls);
    assert(vm_pt64_release_empty_tables(&pt,scratch,POOL_SIZE,pool.active)==VM_PT64_EXISTS);
    expect_mapping(start,payload,VM_PT64_USER|VM_PT64_WRITE);
    struct vm_pt64_mapping old;
    assert(vm_pt64_unmap(&pt,start,&old)==VM_PT64_OK);
    assert(vm_pt64_release_empty_tables(&pt,scratch,POOL_SIZE,pool.active)==VM_PT64_OK);
    check_root_empty();
    puts("PASS: table-only reservation, reuse, ordinary map and empty cleanup");
    reset(); pool.fail_after=3;
    assert(vm_pt64_reserve_tables(&pt,start,end,0,&workspace)==VM_PT64_NOMEM);
    check_root_empty();
    pool.fail_after=-1;
    assert(vm_pt64_reserve_tables(&pt,start,end,0,&workspace)==VM_PT64_OK);
    assert(vm_pt64_release_empty_tables(&pt,scratch,POOL_SIZE,pool.active)==VM_PT64_OK);
    check_root_empty();
    puts("PASS: table reservation allocation failure rolls back and retry succeeds");
}

static void
test_complete_user_count(uint64_t payload)
{
    struct vm_pt64_page seen[POOL_SIZE];
    size_t count=0;
    uint64_t va=LOW_VA+UINT64_C(0x1ff000);
    reset();
    assert(vm_pt64_count_user_pages(&pt,seen,POOL_SIZE,pool.active,16,&count)==VM_PT64_OK);
    assert(count==0);
    assert(vm_pt64_reserve_tables(&pt,va,va+2*VM_PT64_PAGE_SIZE,0,&workspace)==VM_PT64_OK);
    assert(vm_pt64_count_user_pages(&pt,seen,POOL_SIZE,pool.active,16,&count)==VM_PT64_OK);
    assert(count==0);
    assert(vm_pt64_map(&pt,va,payload,VM_PT64_USER|VM_PT64_WRITE)==VM_PT64_OK);
    assert(vm_pt64_map(&pt,va+VM_PT64_PAGE_SIZE,payload+VM_PT64_PAGE_SIZE,
        VM_PT64_USER|VM_PT64_EXEC)==VM_PT64_OK);
    assert(vm_pt64_count_user_pages(&pt,seen,POOL_SIZE,pool.active,16,&count)==VM_PT64_OK);
    assert(count==2);
    struct vm_pt64_user_page list[2];
    assert(vm_pt64_snapshot_user(&pt,seen,POOL_SIZE,pool.active,list,2,&count)==VM_PT64_OK);
    assert(count==2 && list[0].va==va && list[0].phys==payload &&
        list[0].prot==(VM_PT64_USER|VM_PT64_WRITE) &&
        list[1].va==va+VM_PT64_PAGE_SIZE &&
        list[1].phys==payload+VM_PT64_PAGE_SIZE &&
        list[1].prot==(VM_PT64_USER|VM_PT64_EXEC));
    count=9;
    assert(vm_pt64_count_user_pages(&pt,seen,POOL_SIZE,pool.active,1,&count)==VM_PT64_NOMEM);
    assert(count==9);
    assert(vm_pt64_snapshot_user(&pt,seen,POOL_SIZE,pool.active,list,1,&count)==VM_PT64_NOMEM);
    assert(count==9 && list[0].va==va && list[1].va==va+VM_PT64_PAGE_SIZE);
    expect_mapping(va,payload,VM_PT64_USER|VM_PT64_WRITE);
    expect_mapping(va+VM_PT64_PAGE_SIZE,payload+VM_PT64_PAGE_SIZE,VM_PT64_USER|VM_PT64_EXEC);
    struct vm_pt64_mapping old;
    assert(vm_pt64_unmap(&pt,va,&old)==VM_PT64_OK);
    assert(vm_pt64_count_user_pages(&pt,seen,POOL_SIZE,pool.active,16,&count)==VM_PT64_OK);
    assert(count==1);
    assert(vm_pt64_unmap(&pt,va+VM_PT64_PAGE_SIZE,&old)==VM_PT64_OK);
    check_root_empty();
    puts("PASS: complete private user snapshot count, empty reservations and bounded capacity");
}

static void
test_sparse_insert(uint64_t first)
{
    const struct vm_pt64_user_page pages[] = {
        {LOW_VA, first, VM_PT64_USER|VM_PT64_EXEC},
        {LOW_VA+UINT64_C(0x200000), first+UINT64_C(0x8000), VM_PT64_USER|VM_PT64_WRITE},
        {LOW_VA+UINT64_C(0x40000000), first+UINT64_C(0x2000), VM_PT64_USER}
    };
    reset();
    assert(vm_pt64_insert_user_pages(&pt,pages,3,&workspace)==VM_PT64_INVALID);
    pt.reserved_base=frame(0);
    pt.reserved_end=frame(POOL_SIZE);
    assert(vm_pt64_insert_user_pages(&pt,pages,3,&workspace)==VM_PT64_OK);
    for (unsigned i=0;i<3;i++) expect_mapping(pages[i].va,pages[i].phys,pages[i].prot);
    expect_missing(LOW_VA+VM_PT64_PAGE_SIZE);
    struct vm_pt64_mapping old;
    for (unsigned i=0;i<3;i++) assert(vm_pt64_unmap(&pt,pages[i].va,&old)==VM_PT64_OK);
    check_root_empty();
    puts("PASS: sparse private manifest preserves each logical mapping and holes");
    reset();
    pt.reserved_base=frame(0);
    pt.reserved_end=frame(POOL_SIZE);
    assert(vm_pt64_map(&pt,pages[2].va,pages[2].phys,pages[2].prot)==VM_PT64_OK);
    save_tree();
    assert(vm_pt64_insert_user_pages(&pt,pages,3,&workspace)==VM_PT64_EXISTS);
    assert_unchanged();
    assert(vm_pt64_unmap(&pt,pages[2].va,&old)==VM_PT64_OK);
    for (int fail=0;fail<6;fail++) {
        pool.fail_after=fail;
        save_tree();
        assert(vm_pt64_insert_user_pages(&pt,pages,3,&workspace)==VM_PT64_NOMEM);
        assert_unchanged();
    }
    pool.fail_after=-1;
    assert(vm_pt64_insert_user_pages(&pt,pages,3,&workspace)==VM_PT64_OK);
    for (unsigned i=0;i<3;i++) expect_mapping(pages[i].va,pages[i].phys,pages[i].prot);
    puts("PASS: sparse private insertion transaction preserves pre-existing mappings and retries after capacity failure");
    reset();
    pt.reserved_base=frame(0);
    pt.reserved_end=frame(POOL_SIZE);
    struct vm_pt64_user_page bad[3];
    memcpy(bad,pages,sizeof(bad));
    bad[2].va=bad[1].va;
    save_tree();
    assert(vm_pt64_insert_user_pages(&pt,bad,3,&workspace)==VM_PT64_INVALID);
    assert_unchanged();
    memcpy(bad,pages,sizeof(bad));
    bad[2].phys=frame(POOL_SIZE-1);
    assert(vm_pt64_insert_user_pages(&pt,bad,3,&workspace)==VM_PT64_INVALID);
    assert_unchanged();
    const struct vm_pt64_workspace short_space={undo,1,allocated,1};
    assert(vm_pt64_insert_user_pages(&pt,pages,3,&short_space)==VM_PT64_NOMEM);
    assert_unchanged();
    pt.reserved_end=frame(1);
    assert(vm_pt64_insert_user_pages(&pt,pages,3,&workspace)==VM_PT64_CORRUPT);
    assert_unchanged();
    puts("PASS: sparse insertion requires sorted retained pages and enough reserved table storage");
}

static void
test_sparse_replace(uint64_t first)
{
    const struct vm_pt64_user_page list[] = {
        {LOW_VA, first+VM_PT64_PAGE_SIZE, VM_PT64_USER|VM_PT64_EXEC},
        {LOW_VA+UINT64_C(0x40000000), first+UINT64_C(0x7000), VM_PT64_USER|VM_PT64_WRITE}
    };
    reset();
    pt.reserved_base=frame(0);
    pt.reserved_end=frame(POOL_SIZE);
    assert(vm_pt64_map(&pt,LOW_VA,first,VM_PT64_USER|VM_PT64_WRITE)==VM_PT64_OK);
    assert(vm_pt64_map(&pt,LOW_VA+UINT64_C(0x4000),first+UINT64_C(0x9000),VM_PT64_USER)==VM_PT64_OK);
    for (int fail=0;fail<2;++fail) {
        save_tree();
        pool.fail_after=fail;
        assert(vm_pt64_replace_user_pages(&pt,list,2,&workspace)==VM_PT64_NOMEM);
        assert_unchanged();
    }
    pool.fail_after=-1;
    assert(vm_pt64_replace_user_pages(&pt,list,2,&workspace)==VM_PT64_OK);
    for (unsigned i=0;i<2;++i) expect_mapping(list[i].va,list[i].phys,list[i].prot);
    expect_mapping(LOW_VA+UINT64_C(0x4000),first+UINT64_C(0x9000),VM_PT64_USER);
    expect_missing(LOW_VA+UINT64_C(0x1000));
    puts("PASS: sparse replacement updates retained leaves atomically and preserves unlisted mappings");
    reset();
    pt.reserved_base=frame(0);
    pt.reserved_end=frame(POOL_SIZE);
    assert(vm_pt64_map(&pt,LOW_VA,first,VM_PT64_WRITE)==VM_PT64_OK);
    save_tree();
    assert(vm_pt64_replace_user_pages(&pt,list,2,&workspace)==VM_PT64_PROTECTION);
    assert_unchanged();
    puts("PASS: user replacement preserves existing supervisor mappings");
}

int
main(void)
{
    const uint64_t first = HIGH_PHYS + UINT64_C(0x1000000);
    const uint64_t second = first + VM_PT64_PAGE_SIZE;
    struct vm_pt64_mapping m;
    reset();
    /* Physical and virtual addresses exceed 4 GiB; second mapping shares
     * the table chain while upper-half mapping takes a distinct branch. */
    assert(vm_pt64_map(&pt, LOW_VA, first, VM_PT64_USER | VM_PT64_EXEC) == VM_PT64_OK);
    assert(pool.active == 4);
    expect_mapping(LOW_VA, first, VM_PT64_USER | VM_PT64_EXEC);
    assert(vm_pt64_map(&pt, LOW_VA + VM_PT64_PAGE_SIZE, second,
        VM_PT64_USER | VM_PT64_WRITE) == VM_PT64_OK);
    assert(pool.active == 4);
    expect_mapping(LOW_VA + VM_PT64_PAGE_SIZE, second, VM_PT64_USER | VM_PT64_WRITE);
    assert(vm_pt64_map(&pt, HIGH_VA, first, VM_PT64_WRITE | VM_PT64_GLOBAL |
        VM_PT64_NOCACHE | VM_PT64_WRITETHROUGH) == VM_PT64_OK);
    expect_mapping(HIGH_VA, first, VM_PT64_WRITE | VM_PT64_GLOBAL |
        VM_PT64_NOCACHE | VM_PT64_WRITETHROUGH);
    assert(pool.active == 7);
    for (unsigned level = 1; level <= 4; ++level) {
        assert(*entry_at(LOW_VA, level) & VM_PT64_PTE_U);
        assert(!(*entry_at(HIGH_VA, level) & VM_PT64_PTE_U));
    }
    assert(!(*entry_at(LOW_VA, 1) & (VM_PT64_PTE_NX | VM_PT64_PTE_W)));
    assert((*entry_at(LOW_VA + VM_PT64_PAGE_SIZE, 1) & (VM_PT64_PTE_NX | VM_PT64_PTE_W)) ==
        (VM_PT64_PTE_NX | VM_PT64_PTE_W));
    assert(vm_pt64_map(&pt, LOW_VA, second, VM_PT64_USER) == VM_PT64_EXISTS);
    expect_mapping(LOW_VA, first, VM_PT64_USER | VM_PT64_EXEC);
    puts("PASS: real pt64 above-4GiB mappings, canonical high half, shared tables, W^X and exact user permissions");

    /* Preserve hardware A/D on protection changes; do not move the frame. */
    *entry_at(LOW_VA, 1) |= VM_PT64_PTE_A | VM_PT64_PTE_D;
    assert(vm_pt64_protect(&pt, LOW_VA, VM_PT64_USER | VM_PT64_WRITE) == VM_PT64_OK);
    assert((*entry_at(LOW_VA, 1) & (VM_PT64_PTE_A | VM_PT64_PTE_D)) ==
        (VM_PT64_PTE_A | VM_PT64_PTE_D));
    expect_mapping(LOW_VA, first, VM_PT64_USER | VM_PT64_WRITE);
    assert(vm_pt64_protect(&pt, LOW_VA, VM_PT64_EXEC) == VM_PT64_OK);
    expect_mapping(LOW_VA, first, VM_PT64_EXEC);
    assert(vm_pt64_protect(&pt, LOW_VA, VM_PT64_EXEC | VM_PT64_WRITE) == VM_PT64_INVALID);
    expect_mapping(LOW_VA, first, VM_PT64_EXEC);
    assert(vm_pt64_unmap(&pt, LOW_VA, &m) == VM_PT64_OK);
    assert(m.phys == first && m.prot == VM_PT64_EXEC);
    expect_missing(LOW_VA);
    expect_mapping(LOW_VA + VM_PT64_PAGE_SIZE, second, VM_PT64_USER | VM_PT64_WRITE);
    assert(pool.active == 7);
    assert(vm_pt64_unmap(&pt, LOW_VA + VM_PT64_PAGE_SIZE, &m) == VM_PT64_OK);
    assert(pool.active == 4);
    assert(vm_pt64_unmap(&pt, HIGH_VA, &m) == VM_PT64_OK);
    check_root_empty();
    puts("PASS: pt64 protect preserves frame and A/D; detach/prune respects shared tables");

    /* Allocate failure at every intermediate level; no root entry becomes
     * visible, all previously staged table pages are released. */
    for (int fail = 0; fail < 3; ++fail) {
        reset();
        pool.fail_after = fail;
        assert(vm_pt64_map(&pt, LOW_VA, first, VM_PT64_USER | VM_PT64_EXEC) == VM_PT64_NOMEM);
        check_root_empty();
        assert(pool.release_calls == (unsigned)fail);
        assert(pool.alloc_calls == (unsigned)fail + 1);
        expect_missing(LOW_VA);
        pool.fail_after = -1;
        assert(vm_pt64_map(&pt, LOW_VA, first, VM_PT64_USER | VM_PT64_EXEC) == VM_PT64_OK);
        expect_mapping(LOW_VA, first, VM_PT64_USER | VM_PT64_EXEC);
    }
    reset();
    pool.alias_root = 1;
    assert(vm_pt64_map(&pt, LOW_VA, first, VM_PT64_USER) == VM_PT64_CORRUPT);
    assert(pool.release_calls == 0);
    check_root_empty();
    pool.alias_root = 0;
    const struct vm_pt64_ops init_ops = { allocate, resolve, release };
    struct vm_pt64_page init_root = { frame(0), pool.page[0] };
    assert(vm_pt64_init(&pt, init_root, 53, &init_ops, &pool) == VM_PT64_INVALID);
    assert(vm_pt64_init(&pt, init_root, 32, &init_ops, &pool) == VM_PT64_INVALID);
    pool.page[0][0] = 1;
    assert(vm_pt64_init(&pt, init_root, 48, &init_ops, &pool) == VM_PT64_INVALID);
    assert(pool.page[0][0] == 1);
    pool.page[0][0] = 0;
    assert(vm_pt64_map(&pt, LOW_VA, first, VM_PT64_USER) == VM_PT64_OK);
    assert(vm_pt64_unmap(&pt, LOW_VA, &m) == VM_PT64_OK);
    check_root_empty();
    puts("PASS: allocation rollback at all three missing levels; retry succeeds");

    reset();
    assert(vm_pt64_map(&pt, LOW_VA + 1, first, VM_PT64_USER) == VM_PT64_INVALID);
    assert(vm_pt64_map(&pt, LOW_VA, first + 1, VM_PT64_USER) == VM_PT64_INVALID);
    assert(vm_pt64_map(&pt, UINT64_C(0x800000000000), first, 0) == VM_PT64_INVALID);
    assert(vm_pt64_map(&pt, UINT64_C(0xffff7ffffffff000), first, 0) == VM_PT64_INVALID);
    assert(vm_pt64_map(&pt, LOW_VA, UINT64_C(1) << 48, 0) == VM_PT64_INVALID);
    assert(vm_pt64_map(&pt, LOW_VA, first, VM_PT64_USER | VM_PT64_GLOBAL) == VM_PT64_INVALID);
    assert(vm_pt64_map(&pt, LOW_VA, first, VM_PT64_WRITE | VM_PT64_EXEC) == VM_PT64_INVALID);
    assert(vm_pt64_map(&pt, LOW_VA, first, 0x4000u) == VM_PT64_INVALID);
    assert(vm_pt64_map(&pt, LOW_VA, frame(0), VM_PT64_USER) == VM_PT64_INVALID);
    assert(pool.alloc_calls == 0);
    check_root_empty();
    assert(vm_pt64_map(&pt, LOW_VA, frame(0), VM_PT64_WRITE) == VM_PT64_INVALID);
    assert(vm_pt64_map(&pt, HIGH_VA, first, VM_PT64_USER) == VM_PT64_INVALID);
    assert(vm_pt64_map(&pt, HIGH_VA, first, VM_PT64_WRITE) == VM_PT64_OK);
    assert(vm_pt64_protect(&pt, HIGH_VA, VM_PT64_USER | VM_PT64_WRITE) == VM_PT64_INVALID);
    expect_mapping(HIGH_VA, first, VM_PT64_WRITE);
    assert(vm_pt64_unmap(&pt, HIGH_VA, &m) == VM_PT64_OK);
    check_root_empty();
    puts("PASS: malformed addresses/flags, upper-half user and table-frame mappings rejected");

    /* Corrupt parent and leaf entries are not missing slots. No mutation. */
    reset();
    uint64_t *root = entry_at(LOW_VA, 4);
    const uint64_t bad[] = {
        UINT64_C(0x10), /* nonpresent, nonzero */
        frame(0) | VM_PT64_PTE_P | VM_PT64_PTE_W, /* cycle */
        first | VM_PT64_PTE_P | VM_PT64_PTE_W, /* foreign */
        frame(0) | VM_PT64_PTE_P | VM_PT64_PTE_W | UINT64_C(0x80), /* huge */
        frame(0) | VM_PT64_PTE_P | VM_PT64_PTE_W | (UINT64_C(1) << 52)
    };
    for (size_t i = 0; i < sizeof(bad) / sizeof(bad[0]); ++i) {
        *root = bad[i];
        m = (struct vm_pt64_mapping){ first, 99 };
        assert(vm_pt64_lookup(&pt, LOW_VA, &m) == VM_PT64_CORRUPT);
        assert(m.phys == first && m.prot == 99);
        assert(vm_pt64_map(&pt, LOW_VA, second, VM_PT64_USER) == VM_PT64_CORRUPT);
        assert(*root == bad[i] && pool.active == 1 && pool.alloc_calls == 0);
    }
    *root = 0;
    assert(vm_pt64_map(&pt, LOW_VA, first, VM_PT64_USER | VM_PT64_EXEC) == VM_PT64_OK);
    uint64_t saved = *root;
    *root &= ~VM_PT64_PTE_U;
    assert(vm_pt64_lookup(&pt, LOW_VA, &m) == VM_PT64_CORRUPT);
    assert(vm_pt64_unmap(&pt, LOW_VA, &m) == VM_PT64_CORRUPT);
    *root = saved;
    uint64_t *leaf = entry_at(LOW_VA, 1);
    saved = *leaf;
    *leaf = UINT64_C(0x10);
    assert(vm_pt64_map(&pt, LOW_VA, second, VM_PT64_USER) == VM_PT64_CORRUPT);
    assert(*leaf == UINT64_C(0x10));
    *leaf = saved;
    assert(vm_pt64_unmap(&pt, LOW_VA, &m) == VM_PT64_OK);
    check_root_empty();
    puts("PASS: corrupt/nonpresent, huge, foreign, cyclic and inaccessible user walks rejected");

    /* Boundary addresses use all four real 9-bit indices. */
    const uint64_t va[] = { 0, VM_PT64_PAGE_SIZE, UINT64_C(0x1ff000),
        UINT64_C(0x200000), UINT64_C(0x3ffff000), UINT64_C(0x40000000),
        UINT64_C(0x7ffffff000), UINT64_C(0x8000000000),
        UINT64_C(0x7ffffffff000), UINT64_C(0xffff800000000000),
        UINT64_C(0xfffffffffffff000) };
    reset();
    for (unsigned i = 0; i < sizeof(va) / sizeof(va[0]); ++i)
        assert(vm_pt64_map(&pt, va[i], first + (uint64_t)i * VM_PT64_PAGE_SIZE,
            (va[i] >> 47) ? VM_PT64_EXEC : VM_PT64_USER | VM_PT64_EXEC) == VM_PT64_OK);
    for (unsigned i = 0; i < sizeof(va) / sizeof(va[0]); ++i)
        expect_mapping(va[i], first + (uint64_t)i * VM_PT64_PAGE_SIZE,
            (va[i] >> 47) ? VM_PT64_EXEC : VM_PT64_USER | VM_PT64_EXEC);
    for (unsigned i = 0; i < sizeof(va) / sizeof(va[0]); ++i)
        assert(vm_pt64_unmap(&pt, va[i], &m) == VM_PT64_OK);
    check_root_empty();
    puts("PASS: actual four-level mapping crosses all index boundaries and both canonical halves");

    /* If a new user mapping cannot acquire its missing subtree, existing
     * supervisor ancestor permissions and leaf contents must stay intact. */
    reset();
    assert(vm_pt64_map(&pt, LOW_VA, first, VM_PT64_WRITE) == VM_PT64_OK);
    const uint64_t targets[] = { LOW_VA + UINT64_C(0x200000), LOW_VA + UINT64_C(0x40000000) };
    for (unsigned i = 0; i < 2; ++i) {
        uint64_t old_root = *entry_at(LOW_VA, 4);
        uint64_t old_pdpt = *entry_at(LOW_VA, 3);
        unsigned old_active = pool.active;
        pool.fail_after = (int)i;
        assert(vm_pt64_map(&pt, targets[i], second, VM_PT64_USER | VM_PT64_EXEC) == VM_PT64_NOMEM);
        assert(*entry_at(LOW_VA, 4) == old_root && *entry_at(LOW_VA, 3) == old_pdpt);
        assert(pool.active == old_active);
        expect_mapping(LOW_VA, first, VM_PT64_WRITE);
        expect_missing(targets[i]);
    }
    pool.fail_after = -1;
    assert(vm_pt64_unmap(&pt, LOW_VA, &m) == VM_PT64_OK);
    check_root_empty();
    puts("PASS: shared-prefix rollback preserves supervisor ancestors and live mappings");

    /* Deterministic reference model over 64 mappings and 1024 operations.
     * Repeatedly compare every live slot, not just the changed address. */
    reset();
    unsigned model[64] = { 0 };
    uint32_t rng = UINT32_C(0x6d696e69);
    for (unsigned step = 0; step < 1024; ++step) {
        rng = rng * UINT32_C(1664525) + UINT32_C(1013904223);
        unsigned idx = (rng >> 16) & 63u;
        unsigned op = (rng >> 24) & 3u;
        uint64_t addr = LOW_VA + (uint64_t)(idx / 8) * UINT64_C(0x200000) +
            (uint64_t)(idx % 8) * VM_PT64_PAGE_SIZE;
        uint64_t phys = first + (uint64_t)idx * VM_PT64_PAGE_SIZE;
        unsigned prot = (rng & 1u) ? VM_PT64_USER | VM_PT64_EXEC : VM_PT64_USER | VM_PT64_WRITE;
        if (op == 0) {
            assert(vm_pt64_map(&pt, addr, phys, prot) == (model[idx] ? VM_PT64_EXISTS : VM_PT64_OK));
            if (!model[idx]) model[idx] = prot;
        } else if (op == 1) {
            assert(vm_pt64_protect(&pt, addr, prot) == (model[idx] ? VM_PT64_OK : VM_PT64_MISSING));
            if (model[idx]) model[idx] = prot;
        } else if (op == 2) {
            assert(vm_pt64_unmap(&pt, addr, &m) == (model[idx] ? VM_PT64_OK : VM_PT64_MISSING));
            if (model[idx]) assert(m.phys == phys && m.prot == model[idx]);
            model[idx] = 0;
        } else {
            if (model[idx]) expect_mapping(addr, phys, model[idx]);
            else expect_missing(addr);
        }
        for (unsigned j = 0; j < 64; ++j) {
            uint64_t v = LOW_VA + (uint64_t)(j / 8) * UINT64_C(0x200000) +
                (uint64_t)(j % 8) * VM_PT64_PAGE_SIZE;
            if (model[j]) expect_mapping(v, first + (uint64_t)j * VM_PT64_PAGE_SIZE, model[j]);
            else expect_missing(v);
        }
    }
    for (unsigned j = 0; j < 64; ++j) {
        if (model[j]) assert(vm_pt64_unmap(&pt, LOW_VA +
            (uint64_t)(j / 8) * UINT64_C(0x200000) +
            (uint64_t)(j % 8) * VM_PT64_PAGE_SIZE, &m) == VM_PT64_OK);
    }
    check_root_empty();
    puts("PASS: deterministic 1024-operation reference model, all 64 slots checked after each operation");
    test_ranges(first);
    test_table_reservation(first);
    test_complete_user_count(first);
    test_sparse_insert(first);
    test_sparse_replace(first);
    return 0;
}
