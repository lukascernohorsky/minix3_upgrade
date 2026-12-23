/* Typed public references against the actual target header model. */
#include <limits.h>
#include <stdlib.h>
#include <inttypes.h>

_Static_assert(sizeof(int) * CHAR_BIT == 32, "native int");
_Static_assert(sizeof(long) * CHAR_BIT == TEST_BITS, "native long");
_Static_assert(sizeof(long long) * CHAR_BIT == 64, "native long long");
_Static_assert(sizeof(intmax_t) * CHAR_BIT == 64, "native intmax_t");
int (*const libc_magnitude_test_int)(int) = abs;
long (*const libc_magnitude_test_long)(long) = labs;
long long (*const libc_magnitude_test_ll)(long long) = llabs;
intmax_t (*const libc_magnitude_test_max)(intmax_t) = imaxabs;
