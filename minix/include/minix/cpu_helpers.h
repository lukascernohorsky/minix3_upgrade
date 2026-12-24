#ifndef _MINIX_CPU_HELPERS_H
#define _MINIX_CPU_HELPERS_H

/* Machine observation helpers, independent of filesystem headers.
 * Not all machine architectures implement every function. */
#include <stdint.h>

int getprocessor(void);
void _cpuid(uint32_t *eax, uint32_t *ebx, uint32_t *ecx, uint32_t *edx);
void read_tsc(uint32_t *hi, uint32_t *lo);
void read_tsc_64(uint64_t *t);

#endif
