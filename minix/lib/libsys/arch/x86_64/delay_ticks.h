#ifndef MINIX_NATIVE_DELAY_TICKS_H
#define MINIX_NATIVE_DELAY_TICKS_H
#include <errno.h>
#include <stdint.h>
#include <minix/timers.h>
/* Round up and add one tick for the unknown fraction of the current
 * tick. Reject an unrepresentable wrap-safe timer delta. */
static inline int
native_delay_ticks(uint32_t micros, uint32_t hz, clock_t *out)
{
    uint64_t product, ticks;
    if (!out || !hz) return EINVAL;
    if (!micros) { *out=0; return OK; }
    product=(uint64_t)micros*hz;
    ticks=product/UINT64_C(1000000)+(product%UINT64_C(1000000)!=0)+1;
    if (ticks>TMRDIFF_MAX) return EOVERFLOW;
    *out=(clock_t)ticks;
    return OK;
}
#endif
