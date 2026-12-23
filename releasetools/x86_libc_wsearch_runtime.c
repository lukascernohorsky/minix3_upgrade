/* Ordinary host smoke using the archive-linked target objects. */
#include <wchar.h>

extern wchar_t *(*const libc_wsearch_test_string)(const wchar_t *, wchar_t);
extern wchar_t *(*const libc_wsearch_test_array)(const wchar_t *, wchar_t, size_t);

int main(void)
{
    const wchar_t value[] = L"MINIM";
    const wchar_t chars[] = {L'A', L'B', L'C', L'B'};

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
    return 0;
}
