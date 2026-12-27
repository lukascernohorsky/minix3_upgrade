/* Exercise the actual VM region AVL implementation and region_t storage,
 * without allocation, mapping, IPC or a running VM server. */
#include "vm.h"
#include "regionavl.h"
#include <stdint.h>

#define CHECK(x) do { if (!(x)) return __LINE__; } while (0)
#define N 7
static region_t nodes[N], duplicate, replacement, absent;
static region_t *expected[N];
static const vir_bytes keys[N] = {
    0x1000UL, 0x2000UL, 0x5000UL,
#if defined(__LP64__)
    0x100001000UL, 0x100002000UL, 0x200001000UL, 0x200005000UL
#else
    0x10001000UL, 0x10002000UL, 0x20001000UL, 0x20005000UL
#endif
};
static const unsigned order[N] = {3, 1, 5, 0, 2, 4, 6};

_Static_assert(sizeof(((region_t *)0)->vaddr) == sizeof(void *), "native VM region address");
_Static_assert(sizeof(((region_t *)0)->length) == sizeof(void *), "native VM region length");

static int
check_order(region_avl *tree)
{
    region_iter it;
    int i;
    region_start_iter_least(tree, &it);
    for (i = 0; i < N; ++i) {
        if (!expected[i])
            continue;
        CHECK(region_get_iter(&it) == expected[i]);
        region_incr_iter(&it);
    }
    CHECK(region_get_iter(&it) == NULL);
    region_start_iter_greatest(tree, &it);
    for (i = N - 1; i >= 0; --i) {
        if (!expected[i])
            continue;
        CHECK(region_get_iter(&it) == expected[i]);
        region_decr_iter(&it);
    }
    CHECK(region_get_iter(&it) == NULL);
    return 0;
}

int
main(void)
{
    region_avl tree;
    region_iter it;
    unsigned i;
    vir_bytes gap = keys[3] + 1;

    region_init(&tree);
    CHECK(region_is_empty(&tree));
    CHECK(region_search(&tree, keys[0], AVL_EQUAL) == NULL);
    CHECK(region_remove(&tree, keys[0]) == NULL);

    for (i = 0; i < N; ++i) {
        nodes[i].vaddr = keys[i];
        nodes[i].length = 0x1000;
        expected[i] = &nodes[i];
    }
    for (i = 0; i < N; ++i) {
        unsigned k = order[i];
        CHECK(region_insert(&tree, &nodes[k]) == &nodes[k]);
    }
    CHECK(!region_is_empty(&tree));
    CHECK(region_search_least(&tree) == &nodes[0]);
    CHECK(region_search_greatest(&tree) == &nodes[N - 1]);
    CHECK(region_search_root(&tree) != NULL);
    for (i = 0; i < N; ++i)
        CHECK(region_search(&tree, keys[i], AVL_EQUAL) == &nodes[i]);
#if defined(__LP64__)
    /* Three different regions have identical low 32 bits. */
    CHECK((uint32_t)keys[0] == (uint32_t)keys[3]);
    CHECK((uint32_t)keys[3] == (uint32_t)keys[5]);
    CHECK(keys[3] > UINT32_MAX && keys[5] > UINT32_MAX);
#endif

    duplicate.vaddr = keys[3];
    CHECK(region_insert(&tree, &duplicate) == &nodes[3]);
    CHECK(region_search(&tree, keys[3], AVL_EQUAL) == &nodes[3]);
    CHECK(check_order(&tree) == 0);
    CHECK(region_search(&tree, gap, AVL_EQUAL) == NULL);
    CHECK(region_search(&tree, gap, AVL_LESS) == &nodes[3]);
    CHECK(region_search(&tree, gap, AVL_LESS_EQUAL) == &nodes[3]);
    CHECK(region_search(&tree, gap, AVL_GREATER) == &nodes[4]);
    CHECK(region_search(&tree, gap, AVL_GREATER_EQUAL) == &nodes[4]);
    CHECK(region_search(&tree, keys[3], AVL_LESS) == &nodes[2]);
    CHECK(region_search(&tree, keys[3], AVL_GREATER) == &nodes[4]);
    CHECK(region_search(&tree, keys[3], AVL_LESS_EQUAL) == &nodes[3]);
    CHECK(region_search(&tree, keys[3], AVL_GREATER_EQUAL) == &nodes[3]);
    CHECK(region_search(&tree, keys[0], AVL_LESS) == NULL);
    CHECK(region_search(&tree, keys[N - 1], AVL_GREATER) == NULL);
    region_start_iter(&tree, &it, gap, AVL_GREATER_EQUAL);
    CHECK(region_get_iter(&it) == &nodes[4]);
    region_start_iter(&tree, &it, gap, AVL_LESS_EQUAL);
    CHECK(region_get_iter(&it) == &nodes[3]);
    region_start_iter(&tree, &it, gap, AVL_EQUAL);
    CHECK(region_get_iter(&it) == NULL);

    replacement.vaddr = keys[4];
    replacement.length = 0x1000;
    CHECK(region_subst(&tree, &replacement) == &nodes[4]);
    expected[4] = &replacement;
    CHECK(region_search(&tree, keys[4], AVL_EQUAL) == &replacement);
    absent.vaddr = gap;
    CHECK(region_subst(&tree, &absent) == NULL);
    CHECK(check_order(&tree) == 0);

    for (i = 0; i < N; ++i) {
        unsigned k = order[i];
        CHECK(region_remove(&tree, keys[k]) == expected[k]);
        expected[k] = NULL;
        CHECK(region_search(&tree, keys[k], AVL_EQUAL) == NULL);
        CHECK(region_remove(&tree, keys[k]) == NULL);
        CHECK(check_order(&tree) == 0);
    }
    CHECK(region_is_empty(&tree));
    CHECK(region_search_least(&tree) == NULL);
    CHECK(region_search_greatest(&tree) == NULL);
    CHECK(region_search_root(&tree) == NULL);
    return 0;
}
