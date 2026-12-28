/* Host regression of the common scheduler and native cycle accounting.
 * Only the hardware calibration is substituted; no guest boot is claimed. */
#include "kernel/system.h"
#include "kernel/clock.h"
#include "native_boot_vm.h"
#include <sys/sched.h>
#include <string.h>

void panic(const char *fmt, ...) { __builtin_trap(); }
void util_stacktrace(void) { __builtin_trap(); }
void __assert13(const char *file, int line, const char *func, const char *expr)
{ (void)file; (void)line; (void)func; (void)expr; __builtin_trap(); }

int amd64_pit_calibrate_tsc(uint64_t *rate)
{
    *rate=UINT64_C(2000000);
    return OK;
}

/* The test must never access an unadmitted address or a real device. */
int data_copy(endpoint_t from, vir_bytes src, endpoint_t to, vir_bytes dst, size_t n)
{ __builtin_trap(); }
int data_copy_vmcheck(struct proc *p, endpoint_t f, vir_bytes s, endpoint_t t, vir_bytes d, size_t n)
{ __builtin_trap(); }

int main(void)
{
    proc_init();
    system_hz=100;
    cycles_accounting_init();
    if (ms_2_cpu_time(50)!=100000000 || cpu_time_2_ms(100000000)!=50 ||
        cpu_info[0].freq!=2000) return 1;
    struct proc *rs=proc_addr(RS_PROC_NR), *pm=proc_addr(PM_PROC_NR);
    struct proc *sched=proc_addr(SCHED_PROC_NR), *init=proc_addr(INIT_PROC_NR);
    struct proc *kernel=proc_addr(KERNEL);
    struct proc *idle=get_cpulocal_var_ptr(idle_proc);
    struct proc *nodes[]={rs,pm,sched,init};
    for (unsigned i=0;i<__arraycount(nodes);i++) {
        struct proc *p=nodes[i];
        if (get_priv(p,static_priv_id(p->p_nr))!=OK) return 2;
        priv(p)->s_flags=p==rs ? RSYS_F : p==init ? USR_F : SRV_F;
        p->p_cpu=0;
        p->p_priority=SRV_Q;
        p->p_rts_flags=RTS_NO_PRIV|RTS_NO_QUANTUM;
    }
    get_cpulocal_var(proc_ptr)=rs;
    message m={0};
    m.m_lsys_krn_schedctl.flags=SCHEDCTL_FLAG_KERNEL;
    m.m_lsys_krn_schedctl.endpoint=pm->p_endpoint;
    m.m_lsys_krn_schedctl.priority=NR_SCHED_QUEUES;
    m.m_lsys_krn_schedctl.quantum=50;
    m.m_lsys_krn_schedctl.cpu=0;
    if (do_schedctl(rs,&m)!=EINVAL ||
        pm->p_rts_flags!=(RTS_NO_PRIV|RTS_NO_QUANTUM)) return 3;
    m.m_lsys_krn_schedctl.priority=SRV_Q;
    if (do_schedctl(rs,&m)!=OK || pm->p_rts_flags!=RTS_NO_PRIV ||
        pm->p_cpu_time_left!=100000000 || pm->p_scheduler ||
        get_cpulocal_var(run_q_head)[SRV_Q]) return 4;

    message v={0};
    v.m_lsys_krn_sys_privctl.request=SYS_PRIV_ALLOW;
    v.m_lsys_krn_sys_privctl.endpt=pm->p_endpoint;
    if (do_privctl(init,&v)!=EPERM || !RTS_ISSET(pm,RTS_NO_PRIV)) return 5;
    if (do_privctl(rs,&v)!=OK || !proc_is_runnable(pm) ||
        get_cpulocal_var(run_q_head)[SRV_Q]!=pm || do_privctl(rs,&v)!=EPERM)
        return 6;

    m.m_lsys_krn_schedctl.endpoint=sched->p_endpoint;
    if (do_schedctl(rs,&m)!=OK) return 7;
    v.m_lsys_krn_sys_privctl.endpt=sched->p_endpoint;
    if (do_privctl(rs,&v)!=OK || pm->p_nextready!=sched) return 8;
    get_cpulocal_var(proc_ptr)=pm;
    amd64_native_charge_cycles(pm,80000000);
    if (pm->p_cpu_time_left!=20000000 || pm->p_cycles!=80000000) return 9;
    amd64_native_charge_cycles(kernel,20000000);
    amd64_native_charge_cycles(idle,20000000);
    if (pm->p_cpu_time_left!=20000000) return 10;
    amd64_native_charge_cycles(pm,30000000);
    if (pm->p_cpu_time_left || pm->p_cycles!=110000000) return 11;
    RTS_SET(pm,RTS_PREEMPTED);
    amd64_boot_requeue_preempted(pm);
    if (get_cpulocal_var(run_q_head)[SRV_Q]!=sched ||
        sched->p_nextready!=pm || pm->p_nextready) return 12;

    /* SCHED claims INIT, not PM. Privilege release doesn't clear NO_QUANTUM. */
    v.m_lsys_krn_sys_privctl.endpt=init->p_endpoint;
    if (do_privctl(rs,&v)!=OK || init->p_rts_flags!=RTS_NO_QUANTUM) return 13;
    m.m_lsys_krn_schedctl.endpoint=init->p_endpoint;
    m.m_lsys_krn_schedctl.flags=0;
    if (do_schedctl(sched,&m)!=OK || init->p_scheduler!=sched ||
        init->p_rts_flags!=RTS_NO_QUANTUM) return 14;
    message q={0};
    q.m_lsys_krn_schedule.endpoint=init->p_endpoint;
    q.m_lsys_krn_schedule.priority=SRV_Q+1;
    q.m_lsys_krn_schedule.quantum=25;
    q.m_lsys_krn_schedule.cpu=0;
    if (do_schedule(rs,&q)!=EPERM || !RTS_ISSET(init,RTS_NO_QUANTUM) ||
        do_schedule(sched,&q)!=OK || !proc_is_runnable(init) ||
        init->p_cpu_time_left!=50000000 ||
        get_cpulocal_var(run_q_head)[SRV_Q+1]!=init) return 15;
    uint64_t ticks[MINIX_CPUSTATES];
    get_cpu_ticks(0,ticks);
    if (ticks[CP_SYS]!=5 || ticks[CP_INTR]!=1 || ticks[CP_IDLE]!=1 ||
        ticks[CP_USER] || ticks[CP_NICE]) return 16;

    /* Diagnostic formatting of a normal synthetic process must preserve
     * the 64-bit root and following string arguments. No address is read. */
    struct proc probe = {0};
    probe.p_nr=42;
    probe.p_endpoint=42;
    strcpy(probe.p_name,"probe");
    probe.p_priority=3;
    probe.p_user_time=4;
    probe.p_sys_time=5;
    probe.p_cycles=UINT64_C(0x1234567800000042);
    probe.p_cpu=0;
    probe.p_seg.p_cr3=UINT64_C(0x100000123000);
    probe.p_rts_flags=RTS_NO_PRIV;
    probe.p_misc_flags=MF_REPLY_PEND;
    print_proc(&probe);
    return 0;
}
