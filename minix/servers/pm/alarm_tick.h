#ifndef MINIX_PM_ALARM_TICK_H
#define MINIX_PM_ALARM_TICK_H
#include <stdint.h>
#include <sys/types.h>
#include <minix/timers.h>

/* The timer queue compares wrapped clock_t values over at most half the
 * clock range, not the C long range. The caller supplies normalized
 * nonnegative seconds/useconds and a positive system clock frequency. */
static inline clock_t
pm_timer_ticks(uint64_t seconds, unsigned useconds, unsigned hz)
{
    const uint64_t limit=TMRDIFF_MAX;
    if (!hz || useconds>=1000000u || seconds>limit/hz)
        return (clock_t)limit;
    uint64_t whole=seconds*hz;
    uint64_t fractional=((uint64_t)useconds*hz+999999u)/1000000u;
    if (fractional>limit-whole) return (clock_t)limit;
    return (clock_t)(whole+fractional);
}
#endif
