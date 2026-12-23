/* Typed public references against the actual target header model. */
#include <limits.h>
#include <stdlib.h>
#include <inttypes.h>

_Static_assert(sizeof(div_t) == 2 * sizeof(int), "div_t");
_Static_assert(sizeof(ldiv_t) == 2 * sizeof(long), "ldiv_t");
_Static_assert(sizeof(lldiv_t) == 2 * sizeof(long long), "lldiv_t");
_Static_assert(sizeof(imaxdiv_t) == 2 * sizeof(intmax_t), "imaxdiv_t");
_Static_assert(sizeof(long) * CHAR_BIT == TEST_BITS, "native long");
div_t (*const libc_division_test_int)(int, int) = div;
ldiv_t (*const libc_division_test_long)(long, long) = ldiv;
#if TEST_BITS == 64
lldiv_t (*const libc_division_test_ll)(long long, long long) = lldiv;
imaxdiv_t (*const libc_division_test_max)(intmax_t, intmax_t) = imaxdiv;
#endif
