/* Ordinary host smoke using the archive-linked target objects. */
#include <wchar.h>

extern wchar_t *(*const libc_wsearch_test_string)(const wchar_t *, wchar_t);
extern wchar_t *(*const libc_wsearch_test_last)(const wchar_t *, wchar_t);
extern wchar_t *(*const libc_wsearch_test_array)(const wchar_t *, wchar_t, size_t);
extern int (*const libc_wsearch_test_compare)(const wchar_t *, const wchar_t *, size_t);
extern int (*const libc_wsearch_test_strcmp)(const wchar_t *, const wchar_t *);
extern int (*const libc_wsearch_test_strncmp)(const wchar_t *, const wchar_t *, size_t);

int main(void)
{
    const wchar_t value[] = L"MINIM";
    const wchar_t empty[] = L"";
    const wchar_t unicode[] = {0x010d, 0x20ac, 0x010d, 0};
    const wchar_t chars[] = {L'A', L'B', L'C', L'B'};
    const wchar_t other[] = {L'A', L'B', L'D', L'B'};

    if (libc_wsearch_test_string(value, L'M') != value ||
        libc_wsearch_test_string(value, L'N') != value + 2 ||
        libc_wsearch_test_string(value, L'Z') != NULL ||
        libc_wsearch_test_string(value, L'\0') != value + 5)
        return 1;
    if (libc_wsearch_test_array(chars, L'B', 4) != chars + 1 ||
        libc_wsearch_test_array(chars, L'C', 2) != NULL ||
        libc_wsearch_test_array(chars, L'Z', 4) != NULL ||
        libc_wsearch_test_array(chars, L'A', 0) != NULL)
        return 2;
    if (libc_wsearch_test_compare(chars, other, 0) != 0 ||
        libc_wsearch_test_compare(chars, other, 2) != 0 ||
        libc_wsearch_test_compare(chars, other, 4) >= 0 ||
        libc_wsearch_test_compare(other, chars, 4) <= 0 ||
        libc_wsearch_test_compare(chars, chars, 4) != 0)
        return 3;
    if (libc_wsearch_test_last(value, L'M') != value + 4 ||
        libc_wsearch_test_last(value, L'N') != value + 2 ||
        libc_wsearch_test_last(value, L'Z') != NULL ||
        libc_wsearch_test_last(value, L'\0') != value + 5 ||
        libc_wsearch_test_last(empty, L'A') != NULL ||
        libc_wsearch_test_last(empty, L'\0') != empty ||
        libc_wsearch_test_last(unicode, 0x010d) != unicode + 2 ||
        libc_wsearch_test_last(value, L'I') != value + 3)
        return 4;
    if (libc_wsearch_test_strcmp(L"MINIX", L"MINIX") != 0 ||
        libc_wsearch_test_strcmp(L"MINIX", L"MINI") <= 0 ||
        libc_wsearch_test_strcmp(L"MINI", L"MINIX") >= 0 ||
        libc_wsearch_test_strcmp(empty, L"A") >= 0 ||
        libc_wsearch_test_strcmp(unicode, L"A") <= 0)
        return 5;
    if (libc_wsearch_test_strncmp(L"MINIX", L"MINI", 4) != 0 ||
        libc_wsearch_test_strncmp(L"MINIX", L"MINI", 5) <= 0 ||
        libc_wsearch_test_strncmp(L"MINI", L"MINIX", 5) >= 0 ||
        libc_wsearch_test_strncmp(L"A", L"B", 0) != 0 ||
        libc_wsearch_test_strncmp(empty, empty, 3) != 0 ||
        libc_wsearch_test_strncmp(unicode, L"A", 1) <= 0)
        return 6;
    return 0;
}
