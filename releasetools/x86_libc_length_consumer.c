/* Typed public references against the actual target header model. */
#include <limits.h>
#include <string.h>
#include <wchar.h>

_Static_assert(sizeof(size_t) * CHAR_BIT == TEST_BITS, "native size_t");
size_t (*const libc_length_test_narrow)(const char *, size_t) = strnlen;
size_t (*const libc_length_test_wide)(const wchar_t *, size_t) = wcsnlen;
