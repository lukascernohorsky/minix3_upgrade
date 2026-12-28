/* Native BSP helpers shared by the common kernel. */
#include "kernel/kernel.h"
#include <minix/cpu_helpers.h>

void
read_tsc(u32_t *high, u32_t *low)
{
    uint64_t ticks;
    read_tsc_64(&ticks);
    *high = (u32_t)(ticks >> 32);
    *low = (u32_t)ticks;
}

void
halt_cpu(void)
{
    /* Resume with interrupts disabled, as the common idle path requires.
     * STI defers recognition until after HLT, avoiding a lost wakeup. */
    __asm__ volatile("sti; hlt; cli" ::: "memory");
}

void
arch_pause(void)
{
    __asm__ volatile("pause" ::: "memory");
}
