#ifndef MINIX_BLOCK_TRACE_TICKS_H
#define MINIX_BLOCK_TRACE_TICKS_H

#include <stdint.h>
#include <minix/timers.h>

/* Coarse elapsed kernel ticks, not calibrated TSC time. UINT32_MAX is
 * the existing unavailable timestamp sentinel; never publish it as time. */
static inline uint32_t
trace_ticks_elapsed(clock_t start, clock_t now, uint32_t hz)
{
    clock_t ticks=now-start;
    uint64_t micros;

    if (!hz || ticks>TMRDIFF_MAX) return UINT32_MAX;
    micros=(uint64_t)ticks*UINT64_C(1000000)/hz;
    return micros>=UINT32_MAX ? UINT32_MAX : (uint32_t)micros;
}
#endif
