#ifndef __CLOCK_X86_H__
#define __CLOCK_X86_H__

#include "../apic_asm.h"

int init_8253A_timer(unsigned freq);
void stop_8253A_timer(void);
void arch_timer_int_handler(void);
int estimate_cpu_freq_pit2(u64_t *freq, u32_t *bus_hz);

#endif /* __CLOCK_X86_H__ */
