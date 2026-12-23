/* Typed public reference against the actual target header model. */
#include <limits.h>
#include <unistd.h>

_Static_assert(sizeof(ssize_t) * CHAR_BIT == TEST_BITS, "native ssize_t");
void (*const libc_swab_test_pairs)(const void *, void *, ssize_t) = swab;
