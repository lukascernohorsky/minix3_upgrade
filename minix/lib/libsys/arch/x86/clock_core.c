/* Shared MINIX x86 counter helpers; MINIX BSD license. */
#include <stdint.h>
#include <stddef.h>
#include <minix/cpu_helpers.h>
#include <minix/clock_helpers.h>
#include "clock_core.h"

void
read_frclock_64(uint64_t *frclk)
{
	read_tsc_64(frclk);
}

uint64_t
delta_frclock_64(uint64_t base, uint64_t cur)
{
	return cur - base;
}

int
minix_clock_cycles_to_micros(uint64_t ticks, uint32_t frequency_mhz,
    uint32_t *micros)
{
	uint64_t duration;

	if (micros == NULL || frequency_mhz == 0)
		return -1;
	duration = ticks / frequency_mhz;
	if (duration > UINT32_MAX)
		return -1;
	*micros = (uint32_t)duration;
	return 0;
}
