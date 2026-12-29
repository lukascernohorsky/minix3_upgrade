/* Host model for the actual kernel time handlers. Only a local clock record
 * changes. No real clock, guest, RTC, host syscall or process is modified. */
#include "kernel/system.h"
#include <time.h>
#include <stdint.h>
#include <limits.h>
#include <stdio.h>
#include <string.h>

struct kclockinfo kclockinfo;
static int32_t adjustment;
static unsigned writes;
void set_boottime(time_t value) { kclockinfo.boottime=value; writes++; }
time_t get_boottime(void) { return kclockinfo.boottime; }
void set_realtime(clock_t value) { kclockinfo.realtime=value; writes++; }
void set_adjtime_delta(int32_t value) { adjustment=value; writes++; }

static int request(int now,clockid_t clock,time_t sec,long nsec)
{
    message m;
    memset(&m,0,sizeof m);
    m.m_lsys_krn_sys_settime.now=now;
    m.m_lsys_krn_sys_settime.clock_id=clock;
    m.m_lsys_krn_sys_settime.sec=sec;
    m.m_lsys_krn_sys_settime.nsec=nsec;
    return do_settime(NULL,&m);
}
static int rejected(int now,clockid_t clock,time_t sec,long ns,int error)
{
    const unsigned before=writes;
    return request(now,clock,sec,ns)==error && before==writes;
}
int main(void)
{
    kclockinfo.hz=100; kclockinfo.boottime=1000;
    if (request(1,CLOCK_REALTIME,1001,500000000L)!=OK ||
        kclockinfo.realtime!=150 || kclockinfo.boottime!=1000) return 1;
    if (request(1,CLOCK_REALTIME,999,250000000L)!=OK ||
        kclockinfo.boottime!=999 || kclockinfo.realtime!=25) return 2;
    if (request(1,CLOCK_REALTIME,INT64_MAX,0)!=OK ||
        kclockinfo.boottime!=INT64_MAX || kclockinfo.realtime!=0) return 3;
    if (request(1,CLOCK_REALTIME,INT64_MIN,0)!=OK ||
        kclockinfo.boottime!=INT64_MIN || kclockinfo.realtime!=0) return 4;
    if (request(1,CLOCK_REALTIME,INT64_MAX,999999999L)!=OK ||
        kclockinfo.boottime!=INT64_MAX || kclockinfo.realtime!=99) return 5;
    if (request(0,CLOCK_REALTIME,-2,-500000000L)!=OK || adjustment!=-250 ||
        request(0,CLOCK_REALTIME,1,250000000L)!=OK || adjustment!=125) return 6;
    if (!rejected(0,CLOCK_REALTIME,INT64_MAX,0,EOVERFLOW) ||
        !rejected(0,CLOCK_REALTIME,INT64_MIN,0,EOVERFLOW) ||
        !rejected(0,CLOCK_REALTIME,INT32_MAX,0,EOVERFLOW) ||
        !rejected(1,CLOCK_MONOTONIC,100,0,EINVAL) ||
        !rejected(1,CLOCK_REALTIME,100,-1,EINVAL) ||
        !rejected(0,CLOCK_REALTIME,0,1000000000L,EINVAL)) return 7;
    kclockinfo.hz=UINT32_MAX;
    if (request(1,CLOCK_REALTIME,INT64_MAX,500000000L)!=OK ||
        kclockinfo.realtime!=UINT32_C(2147483647)) return 8;
    if (request(0,CLOCK_REALTIME,0,-500000000L)!=OK ||
        adjustment!=-2147483647 ||
        !rejected(0,CLOCK_REALTIME,1,0,EOVERFLOW)) return 9;
    kclockinfo.hz=0;
    if (!rejected(1,CLOCK_REALTIME,100,0,EINVAL)) return 10;
    message m; memset(&m,0,sizeof m);
    m.m_lsys_krn_sys_stime.boot_time=1700000000;
    if (do_stime(NULL,&m)!=OK || kclockinfo.boottime!=1700000000) return 11;
    puts("PASS: actual common clock setters, wall-time rebase, signed adjustment, invalid bounds and native full-rate arithmetic");
    return 0;
}
