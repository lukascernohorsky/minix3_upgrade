#include "pt64_vm_arena.h"
#include <stdint.h>

#define CHECK(e) do { if (!(e)) return __LINE__; } while (0)
#define BASE UINT64_C(0x100000000)
#define N 8u
static _Alignas(4096) uint64_t words[N][VM_PT64_ENTRIES];
static unsigned char used[N];
static struct pt64_vm_arena arena;
static struct vm_pt64_undo undo[8];
static struct vm_pt64_page alloc[6];
static const struct vm_pt64_workspace workspace = {undo, 8, alloc, 6};
int main(void);
int
main(void)
{
    uint64_t phys = BASE + N * VM_PAGE_SIZE, va = UINT64_C(0x200000);
    struct vm_pt64_mapping actual;
    words[0][0] = 123;
    CHECK(pt64_vm_arena_create(&arena, BASE, 32, words[0], N,
        used, N) == EINVAL);
    CHECK(pt64_vm_arena_create(&arena, BASE, 48, words[0], N,
        (unsigned char *)words[0], N) == EINVAL);
    CHECK(pt64_vm_arena_create(&arena, BASE, 48, words[0], N,
        used, N-1) == EINVAL);
    CHECK(words[0][0] == 123 && arena.count == 0);
    CHECK(pt64_vm_arena_create(&arena, BASE, 48, words[0], N,
        used, N) == OK);
    CHECK(arena.count == 1 && arena.pt.pt_tree.root.phys == BASE &&
        words[0][0] == 0 && used[0] == 1);
    CHECK(pt64_vm_arena_create(&arena, BASE, 48, words[0], N,
        used, N) == EINVAL);
    /* Both allocated and yet-unallocated table frames are not payloads. */
    CHECK(vm_pt64_map(&arena.pt.pt_tree, va, BASE, VM_PT64_USER) == VM_PT64_INVALID);
    CHECK(vm_pt64_map(&arena.pt.pt_tree, va, BASE+7*VM_PAGE_SIZE,
        VM_PT64_USER) == VM_PT64_INVALID);
    CHECK(pt64_vm_write(&arena.pt, va, BASE+7*VM_PAGE_SIZE, 2*VM_PAGE_SIZE,
        PTF_PRESENT|PTF_USER, 0, &workspace) == EINVAL);
    CHECK(arena.count == 1);
    CHECK(pt64_vm_write(&arena.pt, va, phys, 2*VM_PAGE_SIZE,
        PTF_PRESENT|PTF_USER|PTF_WRITE, 0, &workspace) == OK);
    CHECK(arena.count == 4 && vm_pt64_lookup(&arena.pt.pt_tree, va,
        &actual) == VM_PT64_OK && actual.phys == phys);
    CHECK(pt64_vm_arena_destroy_empty(&arena) == EBUSY);
    CHECK(pt64_vm_write(&arena.pt, va, MAP_NONE, 2*VM_PAGE_SIZE, 0,
        WMF_OVERWRITE, NULL) == OK);
    CHECK(arena.count == 1);
    for (size_t i = 1; i < N; ++i) {
        CHECK(!used[i]);
        for (size_t j = 0; j < VM_PT64_ENTRIES; ++j)
            CHECK(!words[i][j]);
    }
    CHECK(pt64_vm_arena_destroy_empty(&arena) == OK);
    CHECK(!arena.pages && !arena.count && !used[0]);
    /* Exhaust a tiny reservation: allocation rollback includes all
     * newly acquired table frames, and the empty root remains owned. */
    CHECK(pt64_vm_arena_create(&arena, BASE, 48, words[0], 3, used, N) == OK);
    CHECK(pt64_vm_write(&arena.pt, va, phys, VM_PAGE_SIZE,
        PTF_PRESENT|PTF_USER, 0, &workspace) == ENOMEM);
    CHECK(arena.count == 1 && !used[1] && !used[2]);
    CHECK(pt64_vm_arena_destroy_empty(&arena) == OK);
    /* Retain sealed root until a real active-lifecycle owner exists. */
    CHECK(pt64_vm_arena_create(&arena, BASE, 48, words[0], N, used, N) == OK);
    CHECK(pt64_vm_seal(&arena.pt) == OK);
    CHECK(pt64_vm_arena_destroy_empty(&arena) == EBUSY);
    CHECK(arena.count == 1 && used[0]);
    return 0;
}
