/*
 * Link-only fixture against the actual public target headers. These
 * routines are referenced with their real callback types but are
 * never invoked and the fixture has no executable entry point.
 */
#include <limits.h>
#include <stdlib.h>

_Static_assert(sizeof(long) * CHAR_BIT == TEST_BITS, "native long");
_Static_assert(sizeof(size_t) * CHAR_BIT == TEST_BITS, "native size_t");

void (*const libc_sort_test_qsort)(void *, size_t, size_t,
    int (*)(const void *, const void *)) = qsort;
void (*const libc_sort_test_qsort_r)(void *, size_t, size_t,
    int (*)(const void *, const void *, void *), void *) = qsort_r;
void *(*const libc_sort_test_bsearch)(const void *, const void *, size_t,
    size_t, int (*)(const void *, const void *)) = bsearch;
