#!/bin/sh
# Test the production calendar decoder and snapshot acquisition with
# inert register fixtures. No port I/O, driver registration or clock writes.
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' 0
trap 'exit 1' HUP INT TERM
src=$root/minix/drivers/clock/readclock/arch/i386/arch_readclock.c
cat > "$tmp/test.c" <<'C'
#include <assert.h>
#include <errno.h>
#include <stdio.h>
#include <string.h>
#include <time.h>
#include "cmos.h"
#define OK 0
#define RTCDEV_Y2KBUG 1
static int reads, fail_at, busy, unstable, sec_reads;
static clock_t ticks;
static clock_t getticks(void) { return ticks++; }
static unsigned sys_hz(void) { return 4; }
static int read_register(int reg)
{
    ++reads;
    if (reads == fail_at)
        return -1;
    switch (reg) {
    case RTC_REG_A: return busy ? RTC_A_UIP : 0;
    case RTC_SEC:
        ++sec_reads;
        if (unstable && reads == 10) return 0x22;
        return (sec_reads - 1) % 3 == 0 ? 0x20 : 0x21;
    case RTC_MIN: return 0x59;
    case RTC_HOUR: return 0x23;
    case RTC_MDAY: return 0x29;
    case RTC_MONTH: return 0x02;
    case RTC_YEAR: return 0x24;
    case RTC_REG_B: return RTC_B_24;
    default: assert(0); return -1;
    }
}
C
for fn in rtc_decode_time arch_get_time; do
    awk -v name="$fn" '
        index($0,name "(")==1 {active=1; found++; print "static int"}
        active {print}
        active && $0=="}" {active=0; done++}
        END {if(found!=1 || done!=1 || active) exit 1}' "$src" >> "$tmp/test.c"
done
cat >> "$tmp/test.c" <<'C'
static void reset(void)
{
    reads = fail_at = busy = unstable = sec_reads = 0;
    ticks = 0;
}
static void check_unchanged(const struct tm *t, const struct tm *prev)
{
    assert(t->tm_sec == prev->tm_sec && t->tm_min == prev->tm_min &&
        t->tm_hour == prev->tm_hour && t->tm_mday == prev->tm_mday &&
        t->tm_mon == prev->tm_mon && t->tm_year == prev->tm_year &&
        t->tm_isdst == prev->tm_isdst);
}
int main(void)
{
    struct tm t = { .tm_isdst = -1 }, prev;
    int raw[6] = {0x59,0x59,0x23,0x29,0x02,0x24};
    unsigned invalid = 0;
    assert(rtc_decode_time(&t, raw, RTC_B_24, 0) == 0);
    assert(t.tm_mday == 29 && t.tm_mon == 1 && t.tm_year == 124 &&
        t.tm_sec == 59 && t.tm_isdst == -1);
    prev = t;
    for (unsigned field=0; field<6; ++field) {
        int saved = raw[field];
        for (int b=0;b<256;++b) {
            if ((b & 15) <= 9 && (b >> 4) <= 9) continue;
            raw[field] = b;
            assert(rtc_decode_time(&t,raw,RTC_B_24,0) == EINVAL);
            check_unchanged(&t,&prev);
            ++invalid;
        }
        raw[field] = -1;
        assert(rtc_decode_time(&t,raw,RTC_B_24,0) == EIO);
        check_unchanged(&t,&prev);
        raw[field] = saved;
    }
    raw[5]=0x23;
    assert(rtc_decode_time(&t,raw,RTC_B_24,0) == EINVAL);
    check_unchanged(&t,&prev);
    raw[5]=0; /* 2000, a leap year */
    assert(rtc_decode_time(&t,raw,RTC_B_24,0) == 0 && t.tm_year==100);
    raw[3]=0x31; raw[4]=0x04;
    assert(rtc_decode_time(&t,raw,RTC_B_24,0) == EINVAL);
    raw[3]=0x28; raw[4]=0x02; raw[5]=0x80;
    assert(rtc_decode_time(&t,raw,RTC_B_24,RTCDEV_Y2KBUG)==0 && t.tm_year==100);
    const int bin[6]={59,59,23,29,2,24};
    assert(rtc_decode_time(&t,bin,RTC_B_24|RTC_B_DM_BCD,0)==0 && t.tm_year==124);
    assert(rtc_decode_time(&t,bin,RTC_B_DM_BCD,0)==EINVAL);
    assert(rtc_decode_time(&t,bin,RTC_B_24|RTC_B_SET,0)==EINVAL);
    prev=t;
    for (int fail=1;fail<=16;++fail) {
        reset(); fail_at=fail;
        assert(arch_get_time(&t,0)==EIO);
        check_unchanged(&t,&prev);
        assert(reads==fail);
    }
    reset(); busy=1;
    assert(arch_get_time(&t,0)==ETIMEDOUT);
    check_unchanged(&t,&prev);
    reset();
    assert(arch_get_time(&t,0)==0 && reads==16 && t.tm_sec==21);
    reset(); unstable=1;
    assert(arch_get_time(&t,0)==0 && reads==31 && t.tm_sec==21);
    printf("PASS: %u invalid BCD cases, calendar validation, 16 read failures, timeout, stable/retried snapshots\n",invalid);
    return 0;
}
C
"${CC:-cc}" -std=c17 -Wall -Wextra -Werror ${RTC_TEST_CFLAGS:-} \
    -I"$root/minix/include/arch/i386/include" "$tmp/test.c" -o "$tmp/test"
"$tmp/test"
