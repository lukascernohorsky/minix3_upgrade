/*
 * Link-only fixture using the actual public declarations. No functions
 * are called and the resulting relocatable object is never executed.
 */
#include <sys/types.h>
#include <limits.h>
#include <stdint.h>
#include <strings.h>

_Static_assert(sizeof(long) * CHAR_BIT == TEST_BITS, "native long");
_Static_assert(sizeof(long long) * CHAR_BIT == 64, "long long");

int (*const libc_bits_test_ffs)(int) = ffs;
int (*const libc_bits_test_ffsl)(long) = ffsl;
int (*const libc_bits_test_ffsll)(long long) = ffsll;
unsigned int (*const libc_bits_test_count)(unsigned int) = popcount;
unsigned int (*const libc_bits_test_count32)(uint32_t) = popcount32;
unsigned int (*const libc_bits_test_count64)(uint64_t) = popcount64;
unsigned int (*const libc_bits_test_countl)(unsigned long) = popcountl;
unsigned int (*const libc_bits_test_countll)(unsigned long long) = popcountll;
