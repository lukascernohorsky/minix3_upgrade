#include <minix/syslib.h>
#include <minix/sysutil.h>
#include "delay_ticks.h"

/* Until native TSC calibration is qualified, use actual kernel tick
 * alarms, conservatively rounded up. This is a coarse delay, not a
 * calibrated microsecond busy-wait. Propagate actual kernel errors. */
int
micro_delay(u32_t micros)
{
    u32_t hz;
    clock_t ticks;
    int r;

    if (!micros) return OK;
    r=sys_getinfo(GET_HZ,&hz,sizeof(hz),0,0);
    if (r!=OK) return r;
    r=native_delay_ticks(micros,hz,&ticks);
    if (r!=OK) return r;
    return tickdelay(ticks);
}
