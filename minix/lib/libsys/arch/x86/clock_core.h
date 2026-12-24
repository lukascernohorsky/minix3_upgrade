#ifndef MINIX_X86_LIBSYS_CLOCK_CORE_H
#define MINIX_X86_LIBSYS_CLOCK_CORE_H

#include <stdint.h>

/* Convert ordinary ticks at a known frequency in MHz. Return zero on
 * success; unavailable frequency or an out-of-range result is not a
 * published duration. No calibration or device/IPC access here. */
int minix_clock_cycles_to_micros(uint64_t, uint32_t, uint32_t *);

#endif
