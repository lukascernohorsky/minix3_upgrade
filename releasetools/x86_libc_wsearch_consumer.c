/* Typed public references against the actual target header model. */
#include <limits.h>
#include <string.h>
#include <wchar.h>

_Static_assert(sizeof(size_t) * CHAR_BIT == TEST_BITS, "native size_t");
_Static_assert(sizeof(wchar_t) * CHAR_BIT == 32, "native wchar_t");
wchar_t *(*const libc_wsearch_test_string)(const wchar_t *, wchar_t) = wcschr;
wchar_t *(*const libc_wsearch_test_last)(const wchar_t *, wchar_t) = wcsrchr;
wchar_t *(*const libc_wsearch_test_array)(const wchar_t *, wchar_t, size_t) = wmemchr;
int (*const libc_wsearch_test_compare)(const wchar_t *, const wchar_t *, size_t) = wmemcmp;
int (*const libc_wsearch_test_strcmp)(const wchar_t *, const wchar_t *) = wcscmp;
int (*const libc_wsearch_test_strncmp)(const wchar_t *, const wchar_t *, size_t) = wcsncmp;
size_t (*const libc_wsearch_test_strlen)(const wchar_t *) = wcslen;
size_t (*const libc_wsearch_test_span)(const wchar_t *, const wchar_t *) = wcsspn;
wchar_t *(*const libc_wsearch_test_substr)(const wchar_t *, const wchar_t *) = wcsstr;
size_t (*const libc_wsearch_test_cspan)(const wchar_t *, const wchar_t *) = wcscspn;
wchar_t *(*const libc_wsearch_test_break)(const wchar_t *, const wchar_t *) = wcspbrk;
void *(*const libc_wsearch_test_memset)(void *, int, size_t) = memset;
wchar_t *(*const libc_wsearch_test_copy)(wchar_t *, const wchar_t *) = wcscpy;
wchar_t *(*const libc_wsearch_test_ncopy)(wchar_t *, const wchar_t *, size_t) = wcsncpy;
wchar_t *(*const libc_wsearch_test_cat)(wchar_t *, const wchar_t *) = wcscat;
wchar_t *(*const libc_wsearch_test_ncat)(wchar_t *, const wchar_t *, size_t) = wcsncat;
wchar_t *(*const libc_wsearch_test_wfill)(wchar_t *, wchar_t, size_t) = wmemset;
size_t (*const libc_wsearch_test_lcopy)(wchar_t *, const wchar_t *, size_t) = wcslcpy;
size_t (*const libc_wsearch_test_lcat)(wchar_t *, const wchar_t *, size_t) = wcslcat;
wchar_t *(*const libc_wsearch_test_wmove)(wchar_t *, const wchar_t *, size_t) = wmemmove;
void *(*const libc_wsearch_test_move)(void *, const void *, size_t) = memmove;
