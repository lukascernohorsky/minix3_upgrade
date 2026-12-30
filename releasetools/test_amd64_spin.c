#include <minix/syslib.h>
#include <minix/sysutil.h>
#include <minix/spin.h>
#include <stdint.h>
#include <stdio.h>
#include <errno.h>

static clock_t now;
static u32_t hz=100;
static int query_result, queries, reads;

int sys_getinfo(int request, void *ptr, int len, void *ptr2, int len2)
{
    queries++;
    if (request!=GET_HZ || len!=sizeof(hz) || ptr2 || len2) return EINVAL;
    if (query_result!=OK) return query_result;
    *(u32_t *)ptr=hz;
    return OK;
}
clock_t getticks(void) { reads++; return now; }
void panic(const char *fmt, ...) { (void)fmt; __builtin_trap(); }

int main(void)
{
    spin_t s;
    spin_init(&s,0);
    if (!spin_check(&s) || spin_check(&s) || !SPIN_TIMEOUT(&s) || queries || reads) return 1;
    spin_init(&s,1);
    now=10;
    if (!spin_check(&s) || !spin_check(&s) || SPIN_TIMEOUT(&s) || queries!=1 || reads!=1) return 2;
    now=11;
    if (!spin_check(&s) || SPIN_TIMEOUT(&s)) return 3;
    now=12;
    if (spin_check(&s) || !SPIN_TIMEOUT(&s) || spin_check(&s)) return 4;
    spin_init(&s,10001);
    now=UINT32_MAX-1;
    if (!spin_check(&s) || !spin_check(&s)) return 5;
    now=0;
    if (!spin_check(&s)) return 6;
    now=1;
    if (spin_check(&s) || !SPIN_TIMEOUT(&s)) return 7;
    spin_init(&s,10000);
    now=50;
    if (!spin_check(&s) || !spin_check(&s)) return 8;
    now=49;
    if (spin_check(&s) || !SPIN_TIMEOUT(&s)) return 9;
    spin_init(&s,1);
    query_result=EIO;
    if (!spin_check(&s) || spin_check(&s) || !SPIN_TIMEOUT(&s)) return 10;
    spin_init(&s,1);
    query_result=OK; hz=0;
    if (!spin_check(&s) || spin_check(&s) || !SPIN_TIMEOUT(&s)) return 11;
    spin_init(&s,UINT32_MAX);
    hz=UINT32_MAX;
    if (!spin_check(&s) || spin_check(&s) || !SPIN_TIMEOUT(&s)) return 12;
    puts("PASS native coarse spin zero deadline, rounding, wrap, clock rejection and completion");
    return 0;
}
