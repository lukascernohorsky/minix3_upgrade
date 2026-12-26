#ifndef _MINIX_CPUAVG_HELPERS_H
#define _MINIX_CPUAVG_HELPERS_H 1

#include <minix/type.h>

/* Shared CPU utilization statistics for the kernel and MIB service. */
void cpuavg_init(struct cpuavg *);
void cpuavg_increment(struct cpuavg *, clock_t, clock_t);
uint32_t cpuavg_getstats(const struct cpuavg *, uint32_t *, uint32_t *,
	clock_t, clock_t);
uint32_t cpuavg_getccpu(void);

#endif
