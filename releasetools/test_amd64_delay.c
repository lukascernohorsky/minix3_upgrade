#include <minix/syslib.h>
#include <minix/sysutil.h>
#include <stdio.h>
#include <stdint.h>
#include <errno.h>
#include "delay_ticks.h"
/* Host functional fixture for the actual native provider. Kernel call
 * and timer dependencies are observed only in this test executable. */
static uint32_t hz=100;
static int query_result, timer_result, queries, sleeps;
static clock_t observed;
int sys_getinfo(int request, void *ptr, int len, void *ptr2, int len2)
{
    queries++;
    if (request!=GET_HZ || len!=sizeof(hz) || ptr2 || len2) return EINVAL;
    if (query_result!=OK) return query_result;
    *(uint32_t *)ptr=hz;
    return OK;
}
int tickdelay(clock_t ticks)
{
    sleeps++; observed=ticks; return timer_result;
}
int main(void)
{
    if (micro_delay(0)!=OK || queries || sleeps) return 1;
    if (micro_delay(1)!=OK || observed!=2 || queries!=1 || sleeps!=1) return 2;
    if (micro_delay(10000)!=OK || observed!=2 ||
        micro_delay(10001)!=OK || observed!=3) return 3;
    query_result=EIO;
    if (micro_delay(1)!=EIO || sleeps!=3) return 4;
    query_result=OK; hz=0;
    if (micro_delay(1)!=EINVAL || sleeps!=3) return 5;
    hz=UINT32_MAX;
    if (micro_delay(UINT32_MAX)!=EOVERFLOW || sleeps!=3) return 6;
    hz=100; timer_result=EINTR;
    if (micro_delay(1)!=EINTR || observed!=2 || sleeps!=4) return 7;
    puts("PASS native coarse delay rounding, overflow and real dependency return statuses");
    return 0;
}
