#ifndef _MINIX_PROC_SNAPSHOT_H
#define _MINIX_PROC_SNAPSHOT_H 1

#include <minix/type.h>
#include <minix/proc_status.h>

/* Read-only native process accounting snapshot for MIB. No saved CPU
 * registers, page tables, kernel pointers, privilege or scheduling queues.
 * A kernel and all its services use the same configured native data model. */
struct minix_proc_snapshot {
	uint32_t p_magic;
	endpoint_t p_endpoint;
	endpoint_t p_blocked_on;
	uint32_t p_rts_flags;
	int32_t p_priority;
	uint32_t p_cpu;
	clock_t p_dequeued;
	clock_t p_user_time;
	clock_t p_sys_time;
	uint64_t p_cycles;
	uint64_t p_kcall_cycles;
	uint64_t p_kipc_cycles;
	struct cpuavg p_cpuavg;
	char p_name[PROC_NAME_LEN];
};

#if MINIX_IPC_CONFIG_NATIVE_AMD64
#include <sys/signal.h>
#include <limits.h>

/* PM -> MIB only. Never transfer signal handlers, stack addresses,
 * pending messages or other server-private state. */
struct minix_pm_snapshot {
	int mp_magic;
	unsigned mp_flags;
	pid_t mp_pid, mp_procgrp;
	int mp_parent, mp_tracer, mp_nice;
	clock_t mp_started, mp_child_utime, mp_child_stime;
	uid_t mp_realuid, mp_effuid, mp_svuid;
	gid_t mp_realgid, mp_effgid, mp_svgid;
	int mp_ngroups;
	gid_t mp_sgroups[NGROUPS_MAX];
	sigset_t mp_ignore, mp_catch, mp_sigmask, mp_sigpending;
	char mp_name[PROC_NAME_LEN];
};
#endif

#endif /* _MINIX_PROC_SNAPSHOT_H */
