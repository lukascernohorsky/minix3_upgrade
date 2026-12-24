/* Typed public references against the actual target header model. */
#include <limits.h>
#include <wchar.h>

_Static_assert(sizeof(size_t) * CHAR_BIT == TEST_BITS, "native size_t");
_Static_assert(sizeof(wchar_t) * CHAR_BIT == 32, "native wchar_t");
wchar_t *(*const libc_wsearch_test_string)(const wchar_t *, wchar_t) = wcschr;
wchar_t *(*const libc_wsearch_test_last)(const wchar_t *, wchar_t) = wcsrchr;
wchar_t *(*const libc_wsearch_test_array)(const wchar_t *, wchar_t, size_t) = wmemchr;
int (*const libc_wsearch_test_compare)(const wchar_t *, const wchar_t *, size_t) = wmemcmp;
int (*const libc_wsearch_test_strcmp)(const wchar_t *, const wchar_t *) = wcscmp;
int (*const libc_wsearch_test_strncmp)(const wchar_t *, const wchar_t *, size_t) = wcsncmp;
