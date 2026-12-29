/* Ordinary, first-phase PM exit bookkeeping, using the real exit_proc()
 * and tell_vfs(). External service boundaries are recorded in memory;
 * this fixture does not run kernel, VM, VFS or deliver actual signals. */
#define _TABLE
#include "pm.h"
#include <sys/wait.h>
#include <sys/resource.h>
#include <signal.h>
#include <minix/com.h>
#include "mproc.h"
#include <stdio.h>

#define TARGET_SLOT 20
#define PARENT_SLOT 21
#define CHILD_SLOT 22
#define CALLER_SLOT 23

static struct mproc *target;
static unsigned count;
static int sequence[8];
static pid_t hangup_group;
static int expected_stopped;
enum step { TIMES = 1, STOP, WILL_EXIT, VFS_EXIT, SIGCHLD_NOTICE, HANGUP };

#define EXPECT(expr) do { if (!(expr)) { \
    printf("PM exit bookkeeping failed at line %d\n", __LINE__); \
    __builtin_trap(); \
} } while (0)

static void record(enum step s)
{
    EXPECT(count < sizeof(sequence) / sizeof(sequence[0]));
    sequence[count++] = s;
}

void panic(const char *fmt, ...)
{
    (void)fmt;
    puts("Unexpected PM exit panic");
    __builtin_trap();
}
int sys_times(endpoint_t ep, clock_t *user, clock_t *system, clock_t *uptime,
    time_t *boottime)
{
    EXPECT(ep == target->mp_endpoint && user && system && !uptime && !boottime);
    EXPECT(count == 0);
    *user = 7; *system = 3;
    record(TIMES);
    return OK;
}
int sys_runctl(endpoint_t ep, int action, int flags)
{
    EXPECT(ep == target->mp_endpoint && action == RC_STOP && flags == 0);
    EXPECT(!expected_stopped && count == 1 && sequence[0] == TIMES);
    EXPECT(!(target->mp_flags & PROC_STOPPED));
    record(STOP);
    return OK;
}
int vm_willexit(endpoint_t ep)
{
    EXPECT(ep == target->mp_endpoint && (target->mp_flags & PROC_STOPPED));
    EXPECT(count == (expected_stopped ? 1u : 2u));
    record(WILL_EXIT);
    return OK;
}
int asynsend3(endpoint_t ep, message *m, int flags)
{
    EXPECT(ep == VFS_PROC_NR && flags == AMF_NOREPLY);
    EXPECT(m->m_type == VFS_PM_EXIT && m->VFS_PM_ENDPT == target->mp_endpoint);
    EXPECT((target->mp_flags & PROC_STOPPED) && !(target->mp_flags & VFS_CALL));
    EXPECT(count > 0 && sequence[count - 1] == WILL_EXIT);
    record(VFS_EXIT);
    return OK;
}
void sig_proc(struct mproc *p, int signo, int trace, int ksig)
{
    EXPECT(p == &mproc[PARENT_SLOT] && signo == SIGCHLD);
    EXPECT(trace == TRUE && ksig == FALSE);
    EXPECT((target->mp_flags & (EXITING | ZOMBIE | VFS_CALL | PROC_STOPPED)) ==
        (EXITING | ZOMBIE | VFS_CALL | PROC_STOPPED));
    EXPECT(count > 0 && sequence[count - 1] == VFS_EXIT);
    record(SIGCHLD_NOTICE);
}
int check_sig(pid_t group, int signo, int ksig)
{
    EXPECT(signo == SIGHUP && ksig == FALSE);
    EXPECT(group == -target->mp_procgrp && target->mp_pid == target->mp_procgrp);
    EXPECT(count > 0 && sequence[count - 1] == SIGCHLD_NOTICE);
    EXPECT(mproc[CHILD_SLOT].mp_parent == INIT_PROC_NR);
    hangup_group = group;
    record(HANGUP);
    return OK;
}

/* The ordinary first phase tested here never clears a kernel slot, requests
 * a diagnostic, copies user data, sends a parent reply, or changes an alarm.
 * These boundaries cannot succeed in this fixture. */
int sys_clear(endpoint_t ep) { (void)ep; __builtin_trap(); }
int sys_kill(endpoint_t ep, int sig) { (void)ep; (void)sig; __builtin_trap(); }
int sys_diagctl(int ctl, char *arg1, int arg2)
{ (void)ctl; (void)arg1; (void)arg2; __builtin_trap(); }
int sys_vircopy(endpoint_t src, vir_bytes sv, endpoint_t dst, vir_bytes dv,
    phys_bytes bytes, int flags)
{ (void)src; (void)sv; (void)dst; (void)dv; (void)bytes; (void)flags; __builtin_trap(); }
void reply(int slot, int result) { (void)slot; (void)result; __builtin_trap(); }
void set_alarm(struct mproc *p, clock_t ticks)
{ (void)p; (void)ticks; __builtin_trap(); }
u32_t sys_hz(void) { __builtin_trap(); }

static void exercise(int self, int leader, int stopped)
{
    struct mproc *parent, *child, *caller;
    memset(mproc, 0, sizeof(mproc));
    memset(&m_in, 0, sizeof(m_in));
    memset(sequence, 0, sizeof(sequence));
    count = 0;
    hangup_group = 0;
    expected_stopped = stopped;
    target = &mproc[TARGET_SLOT];
    target->mp_flags = IN_USE | (stopped ? PROC_STOPPED : 0);
    target->mp_endpoint = TARGET_SLOT;
    target->mp_pid = 40;
    target->mp_procgrp = leader ? 40 : 30;
    target->mp_parent = PARENT_SLOT;
    target->mp_child_utime = 1;
    target->mp_child_stime = 2;

    parent = &mproc[PARENT_SLOT];
    parent->mp_flags = IN_USE;
    parent->mp_pid = 30;
    parent->mp_procgrp = 30;
    child = &mproc[CHILD_SLOT];
    child->mp_flags = IN_USE | VFS_CALL;
    child->mp_pid = 41;
    child->mp_procgrp = target->mp_procgrp;
    child->mp_parent = TARGET_SLOT;
    caller = &mproc[CALLER_SLOT];
    caller->mp_flags = IN_USE;
    caller->mp_pid = 50;
    caller->mp_procgrp = 50;
    procs_in_use = 4;
    who_p = self ? TARGET_SLOT : CALLER_SLOT;
    mp = &mproc[who_p];

    /* An orderly own exit or an exit initiated by ordinary PM signal handling
     * both use this routine. No actual signal/IPC is issued by the fixture. */
    if (self) {
        m_in.m_lc_pm_exit.status = 23;
        EXPECT(do_exit() == SUSPEND);
    } else {
        target->mp_sigstatus = SIGTERM;
        exit_proc(target, 0, FALSE);
    }

    EXPECT(target->mp_flags == (IN_USE | PROC_STOPPED | VFS_CALL | EXITING | ZOMBIE));
    EXPECT(target->mp_pid == 40 && procs_in_use == 4);
    EXPECT(target->mp_exitstatus == (self ? 23 : 0));
    EXPECT(target->mp_sigstatus == (self ? 0 : SIGTERM));
    EXPECT(target->mp_child_utime == 8 && target->mp_child_stime == 5);
    EXPECT(parent->mp_child_utime == 0 && parent->mp_child_stime == 0);
    EXPECT(child->mp_parent == INIT_PROC_NR && (child->mp_flags & NEW_PARENT));
    EXPECT(hangup_group == (leader ? -40 : 0));
    EXPECT(count == (unsigned)(4 + !stopped + leader));
}

int main(void)
{
    int self, leader, stopped;
    for (self = 0; self <= 1; ++self)
        for (leader = 0; leader <= 1; ++leader)
            for (stopped = 0; stopped <= 1; ++stopped)
                exercise(self, leader, stopped);
    puts("PASS: actual PM first-phase exit ordering, session group and pending VFS bookkeeping (8 ordinary cases)");
    return 0;
}
