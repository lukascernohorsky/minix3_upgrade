/* Native UP TSC accounting, calibrated against the PC PIT before IRQ0
 * starts. The common scheduler uses cycle units for remaining quantum. */
#include "kernel/kernel.h"
#include "kernel/clock.h"
#include "native_boot_vm.h"
#include <limits.h>
#include <sys/sched.h>
_Static_assert(CPUSTATES==MINIX_CPUSTATES,"CPU state ABI");

static uint64_t cycles_per_ms;
static uint64_t cycles_per_tick;
static uint64_t state_cycles[MINIX_CPUSTATES];

void
cycles_accounting_init(void)
{
    uint64_t rate;
    if (cycles_per_ms || !system_hz ||
        amd64_pit_calibrate_tsc(&rate)!=OK ||
        rate<1000 || rate>UINT64_C(100000000))
        panic("native TSC calibration failed");
    cpu_info[0].freq=(uint32_t)(rate/1000);
    cycles_per_ms=rate;
    cycles_per_tick=rate*1000/system_hz;
    if (!cycles_per_tick) panic("native clock frequency");
    read_tsc_64(get_cpulocal_var_ptr(tsc_ctr_switch));
}

u64_t
ms_2_cpu_time(unsigned ms)
{
    if (!cycles_per_ms) panic("native TSC not calibrated");
    return (uint64_t)ms*cycles_per_ms;
}

unsigned
cpu_time_2_ms(u64_t cycles)
{
    if (!cycles_per_ms) panic("native TSC not calibrated");
    uint64_t ms=cycles/cycles_per_ms;
    return ms>UINT_MAX ? UINT_MAX : (unsigned)ms;
}

/* Same accounting units and process categories as the legacy kernel.
 * Called only with interrupts disabled. Kernel and idle time must never
 * consume a user's quantum. */
void
amd64_native_charge_cycles(struct proc *p, uint64_t delta)
{
    unsigned state;
    p->p_cycles+=delta;
    if (p->p_endpoint>=0) {
        if (p->p_priv!=priv_addr(USER_PRIV_ID)) state=CP_SYS;
        else state=(p->p_misc_flags&MF_NICED) ? CP_NICE : CP_USER;
        p->p_cpu_time_left=delta<p->p_cpu_time_left ?
            p->p_cpu_time_left-delta : 0;
    } else state=p->p_endpoint==IDLE ? CP_IDLE : CP_INTR;
    state_cycles[state]+=delta;

    if (cycles_per_tick) {
        p->p_tick_cycles+=delta;
        while (p->p_tick_cycles>=cycles_per_tick) {
            p->p_tick_cycles-=cycles_per_tick;
            cpuavg_increment(&p->p_cpuavg,kclockinfo.uptime,system_hz);
        }
    }
}

void
context_stop(struct proc *p)
{
    uint64_t now;
    uint64_t *last=get_cpulocal_var_ptr(tsc_ctr_switch);
    if (!cycles_per_ms || !p) panic("native accounting state");
    read_tsc_64(&now);
    if (now<*last) panic("native TSC moved backwards");
    uint64_t delta=now-*last;
    amd64_native_charge_cycles(p,delta);
    if (kbill_ipc) {
        kbill_ipc->p_kipc_cycles+=delta;
        kbill_ipc=NULL;
    }
    if (kbill_kcall) {
        kbill_kcall->p_kcall_cycles+=delta;
        kbill_kcall=NULL;
    }
    *last=now;
}

void
context_stop_idle(void)
{
    context_stop(get_cpulocal_var_ptr(idle_proc));
}

short
cpu_load(void)
{
    uint64_t now;
    read_tsc_64(&now);
    uint64_t *last=get_cpulocal_var_ptr(cpu_last_tsc);
    uint64_t *last_idle=get_cpulocal_var_ptr(cpu_last_idle);
    uint64_t idle=get_cpulocal_var(idle_proc.p_cycles);
    short load=0;
    if (*last && now>*last && idle>=*last_idle) {
        uint64_t elapsed=now-*last, inactive=idle-*last_idle;
        if (inactive<elapsed) {
            uint64_t busy=elapsed-inactive;
            uint64_t value=elapsed>=100 ? busy/(elapsed/100) : busy*100/elapsed;
            load=(short)(value>100 ? 100 : value);
        }
    }
    *last=now;
    *last_idle=idle;
    return load;
}

void
get_cpu_ticks(unsigned int cpu, uint64_t ticks[MINIX_CPUSTATES])
{
    if (cpu || !cycles_per_tick) panic("native CPU accounting index");
    for (unsigned i=0;i<MINIX_CPUSTATES;++i)
        ticks[i]=state_cycles[i]/cycles_per_tick;
}

/* Same raw interrupt-timing ring as the original x86 provider. The
 * random driver, not this collector, estimates entropy. */
void
amd64_randomness_sample(struct k_randomness *rand, int source, uint64_t tsc)
{
    if (!rand || source<0) return;
    unsigned bin=(unsigned)source%RANDOM_SOURCES;
    struct k_randomness_bin *b=&rand->bin[bin];
    if (b->r_size<0 || b->r_size>RANDOM_ELEMENTS || b->r_next<0 ||
        b->r_next>=RANDOM_ELEMENTS) return;
    b->r_buf[b->r_next]=(rand_t)tsc;
    if (b->r_size<RANDOM_ELEMENTS) ++b->r_size;
    b->r_next=(b->r_next+1)%RANDOM_ELEMENTS;
}

void
get_randomness(struct k_randomness *rand, int source)
{
    uint64_t tsc;
    read_tsc_64(&tsc);
    amd64_randomness_sample(rand,source,tsc);
}
