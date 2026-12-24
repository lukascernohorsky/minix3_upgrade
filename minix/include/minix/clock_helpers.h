#ifndef _MINIX_CLOCK_HELPERS_H
#define _MINIX_CLOCK_HELPERS_H

/* Counter observation and modular elapsed ticks, independent of IPC. */
#include <stdint.h>

void read_frclock_64(uint64_t *frclk);
uint64_t delta_frclock_64(uint64_t base, uint64_t cur);
uint32_t frclock_64_to_micros(uint64_t ticks);

#endif
