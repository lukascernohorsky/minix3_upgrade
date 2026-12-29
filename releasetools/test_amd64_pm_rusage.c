/* Exercise actual PM CPU time conversion without kernel/VM/IPC emulation. */
#include "pm.h"
#include <sys/resource.h>
#include <stdio.h>
#include <stdint.h>

static u32_t hz = 100;
u32_t sys_hz(void) { return hz; }

#define CHECK(expr) do { if (!(expr)) { \
    printf("PM rusage test:%d: %s\n", __LINE__, #expr); return 1; \
} } while (0)

int main(void)
{
    struct rusage usage;
    const clock_t max = (clock_t)~(clock_t)0;

    /* Native MINIX uses unsigned 32-bit clock_t on both x86 targets. */
    CHECK(sizeof(clock_t) == 4 && max == UINT32_MAX);
    set_rusage_times(&usage, 0, 1);
    CHECK(usage.ru_utime.tv_sec == 0 && usage.ru_utime.tv_usec == 0);
    CHECK(usage.ru_stime.tv_sec == 0 && usage.ru_stime.tv_usec == 10000);

    /* 4295 ticks are already beyond the old intermediate product width. */
    set_rusage_times(&usage, 4294, 4295);
    CHECK(usage.ru_utime.tv_sec == 42 && usage.ru_utime.tv_usec == 940000);
    CHECK(usage.ru_stime.tv_sec == 42 && usage.ru_stime.tv_usec == 950000);

    set_rusage_times(&usage, max, max - 1);
    CHECK(usage.ru_utime.tv_sec == 42949672 && usage.ru_utime.tv_usec == 950000);
    CHECK(usage.ru_stime.tv_sec == 42949672 && usage.ru_stime.tv_usec == 940000);

    hz = 60;
    set_rusage_times(&usage, 1, 119);
    CHECK(usage.ru_utime.tv_sec == 0 && usage.ru_utime.tv_usec == 16666);
    CHECK(usage.ru_stime.tv_sec == 1 && usage.ru_stime.tv_usec == 983333);
    puts("PASS: actual PM rusage CPU tick conversion preserves long process times");
    return 0;
}
