/* readclock - read the real time clock		Authors: T. Holm & E. Froese
 *
 * Changed to be user-space driver.
 */

/* Legacy BIOS supplies a machine ID. Native EFI may leave the ROM
 * byte erased, in which case probe the AT-compatible clock directly. */
/*    origination          1987-Dec-29              efth                */
/*    robustness	   1990-Oct-06		    C. Sylvain		*/
/* incorp. B. Evans ideas  1991-Jul-06		    C. Sylvain		*/
/*    set time & calibrate 1992-Dec-17		    Kees J. Bot		*/
/*    clock timezone	   1993-Oct-10		    Kees J. Bot		*/
/*    set CMOS clock	   1994-Jun-12		    Kees J. Bot		*/
/************************************************************************/

#include <sys/types.h>
#include <stdlib.h>
#include <unistd.h>
#include <stdio.h>
#include <time.h>
#include <errno.h>
#include <minix/type.h>
#include <minix/const.h>
#include <minix/syslib.h>
#include <minix/sysutil.h>
#include <minix/com.h>
#include <minix/log.h>
#if MINIX_IPC_CONFIG_NATIVE_AMD64
#include "cmos.h"
#else
#include <machine/cmos.h>
#endif

#include "readclock.h"

#define RTC_REG_D_ADDR 0x0d
#define RTC_VALID_TIME 0x80
#define MACH_ID_ADDR	0xFFFFE	/* BIOS Machine ID at FFFF:000E */

#define PC_AT		   0xFC	/* Machine ID byte for PC/AT,
				 * PC/XT286, and PS/2 Models 50, 60 */
#define PS_386		   0xF8	/* Machine ID byte for PS/2 Model 80 */

/* Manufacturers usually use the ID value of the IBM model they emulate.
 * However some manufacturers, notably HP and COMPAQ, have had different
 * ideas in the past.
 *
 * Machine ID byte information source:
 *	_The Programmer's PC Sourcebook_ by Thom Hogan,
 *	published by Microsoft Press
 */

/* used for logging */
static struct log log = {
	.name = "cmos_clock",
	.log_level = LEVEL_INFO,
	.log_func = default_log
};

static int read_register(int reg_addr);
static int write_register(int reg_addr, int value);

static int arch_init(void);
static int arch_get_time(struct tm *t, int flags);
static int arch_set_time(struct tm *t, int flags);
static int arch_pwr_off(void);
static void arch_exit(void);

int
arch_setup(struct rtc *r)
{
	r->init = arch_init;
	r->get_time = arch_get_time;
	r->set_time = arch_set_time;
	r->pwr_off = arch_pwr_off;
	r->exit = arch_exit;

	return OK;
}

static int
arch_init(void)
{
#if MINIX_IPC_CONFIG_NATIVE_AMD64
	/* No BIOS identity mapping on native EFI. Probe the RTC itself. */
	unsigned char mach_id = 0xff;
	int cmos_state;
#else
	int s;
	unsigned char mach_id;
	int cmos_state;

	if ((s = sys_readbios(MACH_ID_ADDR, &mach_id, sizeof(mach_id))) != OK) {
		log_warn(&log, "sys_readbios failed: %d.\n", s);

		return -1;
	}

#endif
	if (mach_id == 0xff) {
		int a = read_register(RTC_REG_A);
		int b = read_register(RTC_REG_B);
		int d = read_register(RTC_REG_D_ADDR);

		/* Reject floating I/O, a stopped divider, a frozen clock,
		 * unsupported 12-hour mode or invalid battery-backed data. */
		if (a < 0 || (a & RTC_A_DV) != RTC_A_DV_OK ||
		    b < 0 || (b & (RTC_B_SET | RTC_B_24)) != RTC_B_24 ||
		    d != RTC_VALID_TIME) {
			log_warn(&log, "No valid AT-compatible RTC detected.\n");
			return -1;
		}
	} else if (mach_id != PS_386 && mach_id != PC_AT) {
		log_warn(&log, "Machine ID unknown.");
		log_warn(&log, "Machine ID byte = %02x\n", mach_id);

		return -1;
	}

	cmos_state = read_register(CMOS_STATUS);
	if (cmos_state < 0)
		return -1;

	if (cmos_state & (CS_LOST_POWER | CS_BAD_CHKSUM | CS_BAD_TIME)) {
		log_warn(&log, "CMOS RAM error(s) found...");
		log_warn(&log, "CMOS state = 0x%02x\n", cmos_state);

		if (cmos_state & CS_LOST_POWER)
			log_warn(&log,
			    "RTC lost power. Reset CMOS RAM with SETUP.");
		if (cmos_state & CS_BAD_CHKSUM)
			log_warn(&log, "CMOS RAM checksum is bad. Run SETUP.");
		if (cmos_state & CS_BAD_TIME)
			log_warn(&log,
			    "Time invalid in CMOS RAM. Reset clock.");
		return -1;
	}

	return OK;
}

/***********************************************************************/
/*                                                                     */
/*    arch_get_time( time )                                            */
/*                                                                     */
/*    Update the structure pointed to by time with the current time    */
/*    as read from CMOS RAM of the RTC.				       */
/*    If necessary, the time is converted into a binary format before  */
/*    being stored in the structure.                                   */
/*                                                                     */
/***********************************************************************/

/* Decode the six calendar registers as one transaction. Invalid BCD
 * nibbles and impossible calendar dates must not reach the caller. */
static int
rtc_decode_time(struct tm *t, const int raw[6], int mode, int flags)
{
    static const int days[] = {31,28,31,30,31,30,31,31,30,31,30,31};
    int v[6], i, year, full_year, maxday;

    if (mode < 0)
        return EIO;
    if ((mode & (RTC_B_SET | RTC_B_24)) != RTC_B_24)
        return EINVAL;
    for (i = 0; i < 6; i++) {
        if (raw[i] < 0 || raw[i] > 255)
            return EIO;
        v[i] = raw[i];
        if ((mode & RTC_B_DM_BCD) == 0) {
            if ((v[i] & 15) > 9 || (v[i] >> 4) > 9)
                return EINVAL;
            v[i] = (v[i] >> 4) * 10 + (v[i] & 15);
        }
    }
    if (v[0] > 59 || v[1] > 59 || v[2] > 23 ||
        v[3] < 1 || v[4] < 1 || v[4] > 12 || v[5] > 99)
        return EINVAL;
    year = v[5];
    if (year < 80)
        year += 100;
    if ((flags & RTCDEV_Y2KBUG) && year < 100)
        year += 20;
    full_year = 1900 + year;
    maxday = days[v[4] - 1];
    if (v[4] == 2 && full_year % 4 == 0 &&
        (full_year % 100 != 0 || full_year % 400 == 0))
        maxday++;
    if (v[3] > maxday)
        return EINVAL;

    t->tm_sec = v[0];
    t->tm_min = v[1];
    t->tm_hour = v[2];
    t->tm_mday = v[3];
    t->tm_mon = v[4] - 1;
    t->tm_year = year;
    return OK;
}

static int
arch_get_time(struct tm *t, int flags)
{
    static const int regs[] = {
        RTC_SEC, RTC_MIN, RTC_HOUR, RTC_MDAY, RTC_MONTH, RTC_YEAR
    };
    int raw[6], osec, n, mode, a, i, value, stable;
    clock_t start = getticks();
    unsigned long limit = 3UL * sys_hz();

    do {
        osec = -1;
        n = 0;
        do {
            if ((unsigned long)getticks() - (unsigned long)start >= limit)
                return ETIMEDOUT;
            a = read_register(RTC_REG_A);
            if (a < 0)
                return EIO;
            if (a & RTC_A_UIP)
                continue;
            value = read_register(RTC_SEC);
            if (value < 0)
                return EIO;
            raw[0] = value;
            if (value != osec) {
                osec = value;
                n++;
            }
        } while (n < 2);

        for (i = 1; i < 6; i++) {
            raw[i] = read_register(regs[i]);
            if (raw[i] < 0)
                return EIO;
        }

        /* Verify that every byte belongs to the same calendar sample.
         * A read error is not an unstable sample to retry. */
        stable = 1;
        for (i = 0; i < 6; i++) {
            value = read_register(regs[i]);
            if (value < 0)
                return EIO;
            if (value != raw[i])
                stable = 0;
        }
    } while (!stable);

    mode = read_register(RTC_REG_B);
    return rtc_decode_time(t, raw, mode, flags);
}

static int
read_register(int reg_addr)
{
	u32_t r;

	if (sys_outb(RTC_INDEX, reg_addr) != OK) {
		log_warn(&log, "outb failed of %x\n", RTC_INDEX);
		return -1;
	}
	if (sys_inb(RTC_IO, &r) != OK) {
		log_warn(&log, "inb failed of %x (index %x) failed\n", RTC_IO,
		    reg_addr);
		return -1;
	}
	return r <= 0xff ? (int)r : -1;
}

/***********************************************************************/
/*                                                                     */
/*    arch_set_time( time )                                            */
/*                                                                     */
/*    Set the CMOS RTC to the time found in the structure.             */
/*                                                                     */
/***********************************************************************/

static int
arch_set_time(struct tm *t, int flags)
{
	int regA, regB;

	if ((flags & RTCDEV_CMOSREG) == RTCDEV_CMOSREG) {
		/* Set A and B registers to their proper values according to the AT
		 * reference manual.  (For if it gets messed up, but the BIOS doesn't
		 * repair it.)
		 */
		write_register(RTC_REG_A, RTC_A_DV_OK | RTC_A_RS_DEF);
		write_register(RTC_REG_B, RTC_B_24);
	}

	/* Inhibit updates. */
	regB = read_register(RTC_REG_B);
	write_register(RTC_REG_B, regB | RTC_B_SET);

	t->tm_mon++;		/* Counts from 1. */

	if ((flags & RTCDEV_Y2KBUG) == RTCDEV_Y2KBUG) {
		/* Set the clock back 20 years to avoid Y2K bug, good until 2020. */
		if (t->tm_year >= 100)
			t->tm_year -= 20;
	}

	if ((regB & 0x04) == 0) {
		/* Convert binary to BCD (default RTC mode) */
		t->tm_year = dec_to_bcd(t->tm_year % 100);
		t->tm_mon = dec_to_bcd(t->tm_mon);
		t->tm_mday = dec_to_bcd(t->tm_mday);
		t->tm_hour = dec_to_bcd(t->tm_hour);
		t->tm_min = dec_to_bcd(t->tm_min);
		t->tm_sec = dec_to_bcd(t->tm_sec);
	}
	write_register(RTC_YEAR, t->tm_year);
	write_register(RTC_MONTH, t->tm_mon);
	write_register(RTC_MDAY, t->tm_mday);
	write_register(RTC_HOUR, t->tm_hour);
	write_register(RTC_MIN, t->tm_min);
	write_register(RTC_SEC, t->tm_sec);

	/* Stop the clock. */
	regA = read_register(RTC_REG_A);
	write_register(RTC_REG_A, regA | RTC_A_DV_STOP);

	/* Allow updates and restart the clock. */
	write_register(RTC_REG_B, regB);
	write_register(RTC_REG_A, regA);

	return OK;
}

static int
write_register(int reg_addr, int value)
{
	if (sys_outb(RTC_INDEX, reg_addr) != OK) {
		log_warn(&log, "outb failed of %x\n", RTC_INDEX);
		return -1;
	}
	if (sys_outb(RTC_IO, value) != OK) {
		log_warn(&log, "outb failed of %x (index %x)\n", RTC_IO,
		    reg_addr);
		return -1;
	}

	return OK;
}

static int
arch_pwr_off(void)
{
	/* Not Implemented */
	return ENOSYS;
}

static void
arch_exit(void)
{
	/* Nothing to clean up here */
	log_debug(&log, "Exiting...");
}
