#ifndef MINIX_AMD64_ARCH_CLOCK_H
#define MINIX_AMD64_ARCH_CLOCK_H
#include <stdint.h>
int amd64_pit_calibrate_tsc(uint64_t *);
void arch_timer_int_handler(void);
#endif
