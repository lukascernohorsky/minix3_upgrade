#!/bin/sh
# Compile the production probe and time reader with simulated CMOS registers.
set -eu
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
src=minix/drivers/clock/readclock/arch/i386/arch_readclock.c
cat > "$dir/test.c" <<'C'
#include <assert.h>
#include <time.h>
#include <errno.h>
#include <minix/include/arch/i386/include/cmos.h>
#define OK 0
#define RTCDEV_Y2KBUG 1
#define log_warn(...) ((void)0)
#define sys_readbios(addr,ptr,len) (*(ptr)=bios,0)
static int bios, regs[16], ticks, running;
static int read_register(int i) {
    if (i == RTC_SEC && running && ticks > 2) return 0x24;
    return regs[i];
}
static clock_t getticks(void) { return ticks++; }
static unsigned sys_hz(void) { return 60; }
static int bcd_to_dec(int v) { return v/16*10+v%16; }
C
sed -n '/^#define RTC_REG_D_ADDR/,/^#define PS_386/p; /^arch_init(void)$/,/^}/p; /^arch_get_time(struct tm \*t, int flags)$/,/^}/p' "$src" |
    sed '/^arch_/i\
static int
' >> "$dir/test.c"
cat >> "$dir/test.c" <<'C'
int main(void) {
    struct tm tm = {0};
    bios=PC_AT; assert(arch_init()==0);
    bios=PS_386; assert(arch_init()==0);
    bios=0x44; assert(arch_init()!=0);
    bios=0xff; assert(arch_init()!=0);
    regs[RTC_REG_A]=RTC_A_DV_OK;
    regs[RTC_REG_B]=RTC_B_24;
    regs[RTC_REG_D_ADDR]=RTC_VALID_TIME;
    assert(arch_init()==0);
    regs[CMOS_STATUS]=CS_BAD_TIME; assert(arch_init()!=0);
    regs[CMOS_STATUS]=0;
    regs[RTC_REG_A]=0xff; assert(arch_init()!=0);
    regs[RTC_REG_A]=RTC_A_DV_OK;
    assert(arch_get_time(&tm,0)==ETIMEDOUT);
    ticks=0; running=1;
    regs[RTC_MONTH]=0x12; regs[RTC_MDAY]=0x18; regs[RTC_YEAR]=0x26;
    assert(arch_get_time(&tm,0)==0);
    assert(tm.tm_year==126 && tm.tm_mon==11 && tm.tm_mday==18);
    return 0;
}
C
cc -std=c99 -Wall -Werror -I. "$dir/test.c" -o "$dir/test"
"$dir/test"
echo 'RTC fixtures passed'
