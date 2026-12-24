/* Ordinary host smoke using the archive-linked target objects. */
#include <wchar.h>

extern wchar_t *(*const libc_wsearch_test_string)(const wchar_t *, wchar_t);
extern wchar_t *(*const libc_wsearch_test_last)(const wchar_t *, wchar_t);
extern wchar_t *(*const libc_wsearch_test_array)(const wchar_t *, wchar_t, size_t);
extern int (*const libc_wsearch_test_compare)(const wchar_t *, const wchar_t *, size_t);
extern int (*const libc_wsearch_test_strcmp)(const wchar_t *, const wchar_t *);
extern int (*const libc_wsearch_test_strncmp)(const wchar_t *, const wchar_t *, size_t);
extern size_t (*const libc_wsearch_test_strlen)(const wchar_t *);
extern size_t (*const libc_wsearch_test_span)(const wchar_t *, const wchar_t *);
extern wchar_t *(*const libc_wsearch_test_substr)(const wchar_t *, const wchar_t *);
extern size_t (*const libc_wsearch_test_cspan)(const wchar_t *, const wchar_t *);
extern wchar_t *(*const libc_wsearch_test_break)(const wchar_t *, const wchar_t *);

extern void *(*const libc_wsearch_test_memset)(void *, int, size_t);

extern wchar_t *(*const libc_wsearch_test_copy)(wchar_t *, const wchar_t *);
extern wchar_t *(*const libc_wsearch_test_ncopy)(wchar_t *, const wchar_t *, size_t);
extern wchar_t *(*const libc_wsearch_test_cat)(wchar_t *, const wchar_t *);
extern wchar_t *(*const libc_wsearch_test_ncat)(wchar_t *, const wchar_t *, size_t);
extern wchar_t *(*const libc_wsearch_test_wfill)(wchar_t *, wchar_t, size_t);

extern size_t (*const libc_wsearch_test_lcopy)(wchar_t *, const wchar_t *, size_t);
extern size_t (*const libc_wsearch_test_lcat)(wchar_t *, const wchar_t *, size_t);
extern wchar_t *(*const libc_wsearch_test_wmove)(wchar_t *, const wchar_t *, size_t);
extern void *(*const libc_wsearch_test_move)(void *, const void *, size_t);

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
    if (libc_wsearch_test_strlen(value) != 5 ||
        libc_wsearch_test_strlen(empty) != 0 ||
        libc_wsearch_test_strlen(unicode) != 3)
        return 7;
    if (libc_wsearch_test_span(value, L"MI") != 2 ||
        libc_wsearch_test_span(value, L"MIN") != 5 ||
        libc_wsearch_test_span(value, empty) != 0 ||
        libc_wsearch_test_span(empty, L"M") != 0 ||
        libc_wsearch_test_span(unicode, L"\u010d\u20ac") != 3)
        return 8;
    if (libc_wsearch_test_substr(value, L"IM") != value + 3 ||
        libc_wsearch_test_substr(value, L"MINIM") != value ||
        libc_wsearch_test_substr(value, L"MINIMA") != NULL ||
        libc_wsearch_test_substr(value, L"ZZ") != NULL ||
        libc_wsearch_test_substr(value, empty) != value ||
        libc_wsearch_test_substr(empty, L"M") != NULL ||
        libc_wsearch_test_substr(unicode, L"\u20ac\u010d") != unicode + 1)
        return 9;
    if (libc_wsearch_test_cspan(value, L"NI") != 1 ||
        libc_wsearch_test_cspan(value, L"N") != 2 ||
        libc_wsearch_test_cspan(value, empty) != 5 ||
        libc_wsearch_test_cspan(empty, L"MI") != 0 ||
        libc_wsearch_test_cspan(value, L"AB") != 5 ||
        libc_wsearch_test_cspan(unicode, L"\u20acA") != 1)
        return 10;
    if (libc_wsearch_test_break(value, L"NI") != value + 1 ||
        libc_wsearch_test_break(value, L"N") != value + 2 ||
        libc_wsearch_test_break(value, empty) != NULL ||
        libc_wsearch_test_break(empty, L"MI") != NULL ||
        libc_wsearch_test_break(value, L"AB") != NULL ||
        libc_wsearch_test_break(unicode, L"\u20acA") != unicode + 1)
        return 11;
    unsigned char bytes[] = {1, 2, 3, 4, 5, 6};
    if (libc_wsearch_test_memset(bytes + 1, 0x5a, 4) != bytes + 1 ||
        bytes[0] != 1 || bytes[1] != 0x5a || bytes[2] != 0x5a ||
        bytes[3] != 0x5a || bytes[4] != 0x5a || bytes[5] != 6 ||
        libc_wsearch_test_memset(bytes, 0, 0) != bytes || bytes[0] != 1)
        return 12;
    wchar_t buffer[8] = {L'X', L'X', L'X', L'X', L'X', L'X', L'X', L'X'};
    if (libc_wsearch_test_copy(buffer, unicode) != buffer ||
        libc_wsearch_test_compare(buffer, unicode, 4) != 0 || buffer[4] != L'X' ||
        libc_wsearch_test_copy(buffer, empty) != buffer || buffer[0] != 0)
        return 13;
    if (libc_wsearch_test_wfill(buffer, L'X', 8) != buffer ||
        libc_wsearch_test_ncopy(buffer, L"AB", 5) != buffer ||
        buffer[0] != L'A' || buffer[1] != L'B' ||
        buffer[2] != 0 || buffer[3] != 0 || buffer[4] != 0 || buffer[5] != L'X' ||
        libc_wsearch_test_ncopy(buffer, L"CD", 0) != buffer || buffer[0] != L'A')
        return 14;
    if (libc_wsearch_test_wfill(buffer, L'X', 8) != buffer ||
        libc_wsearch_test_ncopy(buffer, L"ABCD", 2) != buffer ||
        buffer[0] != L'A' || buffer[1] != L'B' || buffer[2] != L'X')
        return 15;
    if (libc_wsearch_test_copy(buffer, L"M") != buffer ||
        libc_wsearch_test_cat(buffer, L"I") != buffer ||
        libc_wsearch_test_ncat(buffer, L"NIX", 2) != buffer ||
        libc_wsearch_test_ncat(buffer, L"Z", 0) != buffer ||
        libc_wsearch_test_cat(buffer, empty) != buffer ||
        libc_wsearch_test_ncat(buffer, L"X", 3) != buffer ||
        libc_wsearch_test_strcmp(buffer, L"MINIX") != 0)
        return 16;
    if (libc_wsearch_test_wfill(buffer + 1, 0x20ac, 3) != buffer + 1 ||
        buffer[0] != L'M' || buffer[1] != 0x20ac || buffer[2] != 0x20ac ||
        buffer[3] != 0x20ac || buffer[4] != L'X' ||
        libc_wsearch_test_wfill(buffer, L'Z', 0) != buffer || buffer[0] != L'M')
        return 17;
    if (libc_wsearch_test_wfill(buffer, L'X', 8) != buffer ||
        libc_wsearch_test_lcopy(buffer, unicode, 8) != 3 ||
        libc_wsearch_test_compare(buffer, unicode, 4) != 0 || buffer[4] != L'X' ||
        libc_wsearch_test_lcopy(buffer, L"ABCDE", 3) != 5 ||
        libc_wsearch_test_strcmp(buffer, L"AB") != 0 ||
        libc_wsearch_test_lcopy(buffer, L"XYZ", 0) != 3 ||
        libc_wsearch_test_strcmp(buffer, L"AB") != 0 ||
        libc_wsearch_test_lcopy(buffer, L"Q", 1) != 1 || buffer[0] != 0)
        return 18;
    if (libc_wsearch_test_lcopy(buffer, L"AB", 8) != 2 ||
        libc_wsearch_test_lcat(buffer, L"C", 8) != 3 ||
        libc_wsearch_test_strcmp(buffer, L"ABC") != 0 ||
        libc_wsearch_test_lcat(buffer, L"DEFG", 5) != 7 ||
        libc_wsearch_test_strcmp(buffer, L"ABCD") != 0 ||
        libc_wsearch_test_lcat(buffer, L"XYZ", 0) != 3 ||
        libc_wsearch_test_strcmp(buffer, L"ABCD") != 0 ||
        libc_wsearch_test_lcat(buffer, empty, 8) != 4)
        return 19;
    wchar_t moving[] = L"ABCDE";
    if (libc_wsearch_test_wmove(moving + 1, moving, 4) != moving + 1 ||
        libc_wsearch_test_strcmp(moving, L"AABCD") != 0 ||
        libc_wsearch_test_wmove(moving, moving + 1, 4) != moving ||
        libc_wsearch_test_strcmp(moving, L"ABCDD") != 0 ||
        libc_wsearch_test_wmove(moving, moving + 1, 0) != moving ||
        libc_wsearch_test_wmove(moving, moving, 5) != moving)
        return 20;
    unsigned char moving_bytes[] = {1, 2, 3, 4, 5};
    if (libc_wsearch_test_move(moving_bytes + 1, moving_bytes, 4) != moving_bytes + 1 ||
        moving_bytes[0] != 1 || moving_bytes[1] != 1 ||
        moving_bytes[2] != 2 || moving_bytes[3] != 3 || moving_bytes[4] != 4 ||
        libc_wsearch_test_move(moving_bytes, moving_bytes + 1, 4) != moving_bytes ||
        moving_bytes[0] != 1 || moving_bytes[1] != 2 ||
        moving_bytes[2] != 3 || moving_bytes[3] != 4 ||
        libc_wsearch_test_move(moving_bytes, moving_bytes, 0) != moving_bytes)
        return 21;
    return 0;
}
