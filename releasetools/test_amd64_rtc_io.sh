#!/bin/sh
# Exercise the exact native RTC transaction handler without host port I/O.
set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cat > "$work/test.c" <<'C'
#include <assert.h>
#include <errno.h>
#include <stdio.h>
typedef int endpoint_t;
enum { OK=0, NONE=-1, CHECK_IO_PORT=2, NR_BOOT_MODULES=12, DIO_INPUT_BYTE=1, DIO_OUTPUT_BYTE=2 };
struct priv {
    int s_flags, s_nr_io_range;
    struct { int ior_base, ior_limit; } s_io_tab[1];
};
struct proc { int p_nr, p_endpoint; struct priv policy; };
#define priv(p) (&(p)->policy)
typedef struct {
    struct { unsigned value; } m_lsys_krn_sys_devio, m_krn_lsys_sys_devio;
} message;
static unsigned writes, reads;
static void write_port(unsigned port, unsigned byte) {
    assert(port==0x70 || port==0x71);
    assert(byte<256);
    writes++;
}
static unsigned read_port(unsigned port) {
    assert(port==0x71);
    reads++;
    return 0x80;
}
C
sed -n '/^rtc_byte(struct proc /,/^}/p' minix/kernel/arch/x86_64/pc.c >> "$work/function"
test "$(grep -c '^rtc_byte(' "$work/function")" -eq 1
echo 'static int' >> "$work/test.c"
cat "$work/function" >> "$work/test.c"
cat >> "$work/test.c" <<'C'
int main(void)
{
    struct proc p={14,14,{CHECK_IO_PORT,1,{{0x70,0x71}}}};
    message m={0};
    assert(rtc_byte(&p,&m,0x71,DIO_INPUT_BYTE)==EPERM);
    m.m_lsys_krn_sys_devio.value=13;
    assert(!rtc_byte(&p,&m,0x70,DIO_OUTPUT_BYTE));
    p.p_endpoint+=256;
    assert(rtc_byte(&p,&m,0x71,DIO_INPUT_BYTE)==EPERM);
    assert(!rtc_byte(&p,&m,0x70,DIO_OUTPUT_BYTE));
    assert(!rtc_byte(&p,&m,0x71,DIO_INPUT_BYTE));
    assert(m.m_krn_lsys_sys_devio.value==0x80 && writes==1 && reads==1);
    assert(rtc_byte(&p,&m,0x71,DIO_INPUT_BYTE)==EPERM);
    assert(!rtc_byte(&p,&m,0x70,DIO_OUTPUT_BYTE));
    assert(rtc_byte(&p,&m,0x71,DIO_OUTPUT_BYTE)==EPERM);
    m.m_lsys_krn_sys_devio.value=0x80;
    assert(rtc_byte(&p,&m,0x70,DIO_OUTPUT_BYTE)==EPERM);
    m.m_lsys_krn_sys_devio.value=9;
    assert(!rtc_byte(&p,&m,0x70,DIO_OUTPUT_BYTE));
    assert(!rtc_byte(&p,&m,0x71,DIO_OUTPUT_BYTE));
    p.policy.s_io_tab[0].ior_limit++;
    assert(rtc_byte(&p,&m,0x70,DIO_OUTPUT_BYTE)==EPERM);
    p.policy.s_io_tab[0].ior_limit--;
    p.policy.s_flags=0;
    assert(rtc_byte(&p,&m,0x70,DIO_OUTPUT_BYTE)==EPERM);
    assert(writes==3 && reads==1);
    puts("PASS: native RTC byte policy, range, owner, register and one-use selection");
    return 0;
}
C
cc -std=c17 -Wall -Wextra -Werror "$work/test.c" -o "$work/test"
"$work/test"
