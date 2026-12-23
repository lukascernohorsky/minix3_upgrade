/*
 * Link-only fixture against the actual public target headers. No
 * referenced function is called, no entry point is supplied and the
 * result is never executed. memcpy is deliberately not referenced
 * directly: the copy helpers must find it in the same archive.
 */
#include <limits.h>
#include <stdlib.h>
#include <string.h>
#include <wchar.h>

_Static_assert(sizeof(long) * CHAR_BIT == TEST_BITS, "native long");

long (*const libc_strings_test_a64l)(const char *) = a64l;
char *(*const libc_strings_test_l64a)(long) = l64a;
int (*const libc_strings_test_l64a_r)(long, char *, int) = l64a_r;
void *(*const libc_strings_test_mempcpy)(void *, const void *, size_t) = mempcpy;
char *(*const libc_strings_test_strchrnul)(const char *, int) = strchrnul;
wchar_t *(*const libc_strings_test_wmemcpy)(wchar_t *, const wchar_t *, size_t) = wmemcpy;
wchar_t *(*const libc_strings_test_wmempcpy)(wchar_t *, const wchar_t *, size_t) = wmempcpy;
