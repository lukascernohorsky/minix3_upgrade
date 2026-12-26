#ifndef _KERNEL_PROC_SNAPSHOT_EXPORT_H
#define _KERNEL_PROC_SNAPSHOT_EXPORT_H

#include <minix/proc_snapshot.h>
#include <string.h>
#include "proc.h"

/* Export only actual common accounting fields. Do not copy saved
 * registers, privilege pointers, page tables or process-table padding. */
static inline void
minix_proc_snapshot_export(struct minix_proc_snapshot *out,
    const struct proc *kp)
{
	memset(out, 0, sizeof(*out));
	out->p_magic = kp->p_magic;
	out->p_endpoint = kp->p_endpoint;
	out->p_blocked_on = P_BLOCKEDON(kp);
	out->p_rts_flags = kp->p_rts_flags;
	out->p_priority = kp->p_priority;
	out->p_cpu = kp->p_cpu;
	out->p_dequeued = kp->p_dequeued;
	out->p_user_time = kp->p_user_time;
	out->p_sys_time = kp->p_sys_time;
	out->p_cycles = kp->p_cycles;
	out->p_kcall_cycles = kp->p_kcall_cycles;
	out->p_kipc_cycles = kp->p_kipc_cycles;
	out->p_cpuavg.ca_base = kp->p_cpuavg.ca_base;
	out->p_cpuavg.ca_run = kp->p_cpuavg.ca_run;
	out->p_cpuavg.ca_last = kp->p_cpuavg.ca_last;
	out->p_cpuavg.ca_avg = kp->p_cpuavg.ca_avg;
	memcpy(out->p_name, kp->p_name, sizeof(out->p_name));
}

#endif /* _KERNEL_PROC_SNAPSHOT_EXPORT_H */
