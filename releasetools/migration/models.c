/* Minimal dependencies for portable libc sources. Linux x86 process exit. */
#include <minix/timers.h>
_Static_assert(sizeof(void *) * 8 == BITS && sizeof(long) == sizeof(void *) &&
    sizeof(size_t) == sizeof(void *) && sizeof(wchar_t) == 4 &&
    sizeof(clock_t) == 4, "unexpected data model");

size_t strlen(const char *s)
{
    size_t i = 0;
    while (s[i]) i++;
    return i;
}

size_t wcslen(const wchar_t *s)
{
    size_t i = 0;
    while (s[i]) i++;
    return i;
}

int memcmp(const void *x, const void *y, size_t n)
{
    const unsigned char *a = x, *b = y;
    for (size_t i = 0; i < n; i++)
        if (a[i] != b[i]) return a[i] - b[i];
    return 0;
}

int strncmp(const char *a, const char *b, size_t n)
{
    for (size_t i = 0; i < n; i++) {
        if (a[i] != b[i]) return (unsigned char)a[i] - (unsigned char)b[i];
        if (!a[i]) break;
    }
    return 0;
}

#define CHECK(e) do { if (!(e)) return __LINE__; } while (0)

static int moves(void)
{
    unsigned char buf[64];
    for (unsigned src = 0; src < 16; src++)
        for (unsigned dst = 0; dst < 16; dst++)
            for (unsigned n = 0; n <= 48; n++) {
                for (unsigned i = 0; i < sizeof(buf); i++) buf[i] = i;
                CHECK(memmove(buf + dst, buf + src, n) == buf + dst);
                for (unsigned i = 0; i < sizeof(buf); i++)
                    CHECK(buf[i] == (i >= dst && i < dst+n ? src+i-dst : i));
            }
    return 0;
}

static int strings(void)
{
    const char raw[] = {'a', 0, 'a', 0, 'b'};
    const char *s = "ababa";
    char b[7];
    wchar_t w[7];
    CHECK(memmem(raw, 5, raw+2, 3) == raw+2);
    CHECK(memmem(raw, 4, raw+2, 3) == NULL);
    CHECK(memmem(raw, 0, raw, 0) == raw);
    CHECK(memmem(raw, 1, raw, 2) == NULL);
    CHECK(strnstr(s, "ba", 2) == NULL && strnstr(s, "ba", 3) == s+1);
    CHECK(strnstr(s, "", 0) == s && strnlen(raw, 5) == 1);
    for (unsigned cap = 0; cap <= 6; cap++) {
        for (unsigned i = 0; i < 7; i++) b[i] = w[i] = '#';
        CHECK(strlcpy(b, s, cap) == 5 && wcslcpy(w, L"ababa", cap) == 5);
        CHECK(b[cap] == '#' && w[cap] == '#');
        CHECK(strnlen(b, cap) == (cap ? cap-1 : 0));
        for (unsigned i = 0; i < cap; i++) {
            CHECK(b[i] == (i+1 == cap ? 0 : s[i]));
            CHECK(w[i] == b[i]);
        }
        b[0] = w[0] = 'x';
        b[1] = w[1] = 0;
        CHECK(strlcat(b, "abc", cap) == (cap ? 4u : 3u));
        CHECK(wcslcat(w, L"abc", cap) == (cap ? 4u : 3u));
        CHECK(b[0] == 'x' && w[0] == 'x');
        for (unsigned i = 1; i < cap && i <= 4; i++) {
            CHECK(b[i] == (i+1 == cap ? 0 : "xabc"[i]));
            CHECK(w[i] == b[i]);
        }
    }
    w[0] = 0x10ffff; w[1] = 0; w[2] = 123; w[4] = 77;
    CHECK(wmemmove(w+1, w, 3) == w+1);
    CHECK(w[1] == 0x10ffff && !w[2] && w[3] == 123 && w[4] == 77);
    b[4] = '#';
    swab(s, b, 5);
    CHECK(!memcmp(b, "baba#", 5));
    swab(s, b, -1);
    CHECK(!memcmp(b, "baba#", 5));
    return 0;
}

static minix_timer_t *head, first, second;
static unsigned events;
static void record(int id)
{
    events = 10*events + id;
    if (id == 1 && !tmr_is_set(&first))
        tmrs_settimer(&head, &first, 3, record, 3, NULL, NULL);
}

static int timers(void)
{
    clock_t old, next;
    tmr_inittimer(&first);
    tmr_inittimer(&second);
    CHECK(!tmrs_settimer(&head, &second, 2, record, 9, NULL, &next));
    CHECK(next == 2);
    CHECK(tmrs_settimer(&head, &first, ~0u, record, 1, &old, &next));
    CHECK(old == 2 && next == ~0u);
    CHECK(tmrs_settimer(&head, &second, 1, record, 2, NULL, NULL));
    CHECK(tmrs_exptimers(&head, ~1u, &next) && events == 0 && next == ~0u);
    CHECK(tmrs_exptimers(&head, ~0u, &next) && events == 1 && next == 1);
    CHECK(tmrs_exptimers(&head, 0, NULL) && events == 1);
    CHECK(tmrs_exptimers(&head, 1, &next) && events == 12 && next == 3);
    CHECK(!tmrs_exptimers(&head, 3, NULL) && events == 123 && !head);
    CHECK(!tmrs_settimer(&head, &first, 4, record, 4, NULL, NULL));
    CHECK(tmrs_clrtimer(&head, &first, &old, &next));
    CHECK(old == 4 && !next && !tmr_is_set(&first));
    CHECK(!tmrs_exptimers(&head, 4, NULL) && events == 123);
    return 0;
}

__attribute__((noreturn, force_align_arg_pointer))
void _start(void)
{
    int result = moves();
    if (!result) result = strings();
    if (!result) result = timers();
#if BITS == 32
    __asm__ volatile ("int $0x80" :: "a"(1), "b"(result) : "memory");
#else
    __asm__ volatile ("syscall" :: "a"(60), "D"(result) : "rcx", "r11", "memory");
#endif
    __builtin_unreachable();
}
