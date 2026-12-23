/* Ordinary host smoke using the archive-linked target objects. */
#include <string.h>
#include <wchar.h>

extern size_t (*const libc_length_test_narrow)(const char *, size_t);
extern size_t (*const libc_length_test_wide)(const wchar_t *, size_t);

int main(void)
{
    const char narrow[] = "MINIX";
    const wchar_t wide[] = L"MINIX";

    if (libc_length_test_narrow(narrow, 0) != 0 ||
        libc_length_test_narrow(narrow, 3) != 3 ||
        libc_length_test_narrow(narrow, 5) != 5 ||
        libc_length_test_narrow(narrow, 6) != 5 ||
        libc_length_test_narrow("", 1) != 0)
        return 1;
    if (libc_length_test_wide(wide, 0) != 0 ||
        libc_length_test_wide(wide, 3) != 3 ||
        libc_length_test_wide(wide, 5) != 5 ||
        libc_length_test_wide(wide, 6) != 5 ||
        libc_length_test_wide(L"", 1) != 0)
        return 2;
    return 0;
}
