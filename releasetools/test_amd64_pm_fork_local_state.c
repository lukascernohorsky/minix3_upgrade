/* Exercise the actual PM ordinary fork bookkeeping. External VM and VFS
 * calls are in-memory boundaries; no process or timer is created on host. */
#define _TABLE
#include "pm.h"
#include <signal.h>
#include <minix/com.h>
#include <minix/callnr.h>
#include "mproc.h"
#include <stdio.h>
#include <string.h>

#define PARENT_SLOT 20
static int child_slot, vfs_calls, fork_calls, service_refusal, service_calls;
static int service_success, service_replies;
static endpoint_t child_endpoint;
static minix_timer_t other_timer;
static struct mproc *parent;

#define EXPECT(expr) do { if (!(expr)) { \
    printf("PM fork local state failed at line %d\n", __LINE__); \
    __builtin_trap(); \
} } while (0)

void panic(const char *fmt, ...)
{
    (void)fmt;
    puts("Unexpected PM fork panic");
    __builtin_trap();
}

void __assert13(const char *file, int line, const char *func, const char *expr)
{ (void)file; (void)line; (void)func; (void)expr; __builtin_trap(); }

void reply(int proc_nr, int result)
{
    EXPECT(service_success && proc_nr == child_slot && result == OK);
    EXPECT(mproc[proc_nr].mp_reply.m_pm_lsys_srv_fork.endpt == child_endpoint);
    ++service_replies;
}
static void alarm_cb(int arg) { (void)arg; }

int vm_fork(endpoint_t ep, int slot, endpoint_t *child_ep)
{
    EXPECT(ep == parent->mp_endpoint && slot >= 0 && slot < NR_PROCS);
    EXPECT(!(mproc[slot].mp_flags & IN_USE));
    if (service_success) EXPECT(slot>=NR_BOOT_MODULES);
    if (service_refusal) {
        EXPECT(ep == RS_PROC_NR && slot>=NR_BOOT_MODULES);
        ++service_calls;
        return ENOTSUP;
    }
    ++fork_calls;
    child_slot = slot;
    child_endpoint = service_success ? _ENDPOINT(3, slot) : slot;
    *child_ep = child_endpoint;
    return OK;
}

int asynsend3(endpoint_t ep, message *m, int flags)
{
    EXPECT(ep == VFS_PROC_NR && flags == AMF_NOREPLY);
    EXPECT(m->m_type == (service_success ? VFS_PM_SRV_FORK : VFS_PM_FORK));
    EXPECT(m->VFS_PM_ENDPT == child_endpoint && m->VFS_PM_PENDPT == parent->mp_endpoint);
    EXPECT(m->VFS_PM_CPID == mproc[child_slot].mp_pid);
    ++vfs_calls;
    return OK;
}
clock_t getticks(void) { return 73; }
void sig_proc(struct mproc *p, int signo, int trace, int ksig)
{ (void)p; (void)signo; (void)trace; (void)ksig; __builtin_trap(); }

static void exercise(int active, int pending)
{
    struct mproc *child;
    int i;
    parent = &mproc[PARENT_SLOT];
    parent->mp_flags = IN_USE | (active ? ALARM_ON : 0);
    parent->mp_endpoint = PARENT_SLOT;
    parent->mp_pid = 400;
    parent->mp_procgrp = 400;
    parent->mp_eventsub = NO_EVENTSUB;
    parent->mp_tracer = NO_TRACER;
    parent->mp_scheduler = SCHED_PROC_NR;
    parent->mp_sigact = mpsigact[PARENT_SLOT];
    parent->mp_child_utime = 7;
    parent->mp_child_stime = 3;
    sigemptyset(&parent->mp_sigmask);
    sigaddset(&parent->mp_sigmask, SIGUSR1);
    sigaddset(&parent->mp_sigmask, SIGUSR2);
    sigemptyset(&parent->mp_sigpending);
    sigemptyset(&parent->mp_ksigpending);
    if (pending) {
        sigaddset(&parent->mp_sigpending, SIGUSR1);
        sigaddset(&parent->mp_sigpending, SIGUSR2);
        sigaddset(&parent->mp_ksigpending, SIGUSR2);
    }
    parent->mp_timer.tmr_func = active ? alarm_cb : NULL;
    parent->mp_timer.tmr_next = active ? &other_timer : NULL;
    parent->mp_timer.tmr_exp_time = 99;
    parent->mp_timer.tmr_arg = PARENT_SLOT;
    for (i = 0; i < NR_ITIMERS; i++) parent->mp_interval[i] = 15;
    parent->mp_sigact[SIGUSR1].sa_flags = SA_RESTART;
    who_p = PARENT_SLOT;
    mp = parent;

    EXPECT(do_fork() == SUSPEND);
    child = &mproc[child_slot];
    EXPECT(child != parent && child->mp_pid != parent->mp_pid);
    EXPECT(child->mp_parent == PARENT_SLOT && child->mp_procgrp == parent->mp_procgrp);
    EXPECT(child->mp_flags == (IN_USE | VFS_CALL));
    EXPECT(child->mp_child_utime == 0 && child->mp_child_stime == 0);
    EXPECT(child->mp_sigact == mpsigact[child_slot]);
    EXPECT(child->mp_sigact[SIGUSR1].sa_flags == SA_RESTART);
    EXPECT(sigismember(&child->mp_sigmask, SIGUSR1) == 1);
    EXPECT(sigismember(&child->mp_sigmask, SIGUSR2) == 1);
    EXPECT(sigismember(&child->mp_sigpending, SIGUSR1) == 0);
    EXPECT(sigismember(&child->mp_sigpending, SIGUSR2) == 0);
    EXPECT(sigismember(&child->mp_ksigpending, SIGUSR2) == 0);
    EXPECT(!tmr_is_set(&child->mp_timer) && child->mp_timer.tmr_next == NULL);
    EXPECT(parent->mp_timer.tmr_func == (active ? alarm_cb : NULL));
    EXPECT(parent->mp_timer.tmr_next == (active ? &other_timer : NULL));
    EXPECT(sigismember(&parent->mp_sigpending, SIGUSR1) == pending);
    EXPECT(sigismember(&parent->mp_ksigpending, SIGUSR2) == pending);
    EXPECT(parent->mp_child_utime == 7 && parent->mp_child_stime == 3);
    for (i = 0; i < NR_ITIMERS; i++) {
        EXPECT(child->mp_interval[i] == 0);
        EXPECT(parent->mp_interval[i] == 15);
    }
    EXPECT(child->mp_started == 73);
}

static void exercise_service_refusal(void)
{
    static struct mproc saved[NR_PROCS];
    int usage = procs_in_use, vfs = vfs_calls;
    parent = &mproc[RS_PROC_NR];
    parent->mp_endpoint = RS_PROC_NR;
    parent->mp_flags = IN_USE | PRIV_PROC;
    parent->mp_pid = 2;
    parent->mp_sigact = mpsigact[RS_PROC_NR];
    who_e = who_p = RS_PROC_NR;
    parent->mp_eventsub = NO_EVENTSUB;
    mp = parent;
    memcpy(saved, mproc, sizeof(saved));
    /* Unauthorized requests never reach VM. */
    mp = &mproc[PARENT_SLOT];
    EXPECT(do_srv_fork() == EPERM);
    EXPECT(!memcmp(saved, mproc, sizeof(saved)));
    EXPECT(service_calls == 0);
    mp = parent;
    service_refusal = 1;
    for (unsigned i = 0; i < 16; ++i) {
        EXPECT(do_srv_fork() == ENOTSUP);
        EXPECT(!memcmp(saved, mproc, sizeof(saved)));
        EXPECT(procs_in_use == usage && vfs_calls == vfs);
    }
    service_refusal = 0;
    EXPECT(service_calls == 16);
    puts("PASS: actual PM RS service fork refuses before publishing child or notifying VFS (16 ordinary cases)");
}
static void exercise_service_success(void)
{
    int pid, vfs = vfs_calls, usage = procs_in_use;

    parent->mp_eventsub = NO_EVENTSUB;
    parent->mp_tracer = NO_TRACER;
    parent->mp_reply.m_pm_lsys_srv_fork.endpt = NONE;
    service_success = 1;
    pid = do_srv_fork();
    service_success = 0;
    EXPECT(pid > 0 && pid == mproc[child_slot].mp_pid);
    EXPECT(parent->mp_reply.m_pm_lsys_srv_fork.endpt == child_endpoint);
    EXPECT(mproc[child_slot].mp_endpoint == child_endpoint);
    EXPECT(mproc[child_slot].mp_reply.m_pm_lsys_srv_fork.endpt == child_endpoint);
    EXPECT(vfs_calls == vfs + 1 && service_replies == 1);
    EXPECT(procs_in_use == usage + 1);
    puts("PASS: actual PM RS fork returns the same generation-qualified endpoint to both branches");
}

/* Exercise the real libsys wrapper with a recorded IPC boundary. */
static int wrapper_result;
int _taskcall(endpoint_t dest, int call, message *m)
{
    EXPECT(dest == PM_PROC_NR && call == PM_SRV_FORK);
    EXPECT(m->m_lsys_pm_srv_fork.uid == 12 && m->m_lsys_pm_srv_fork.gid == 34);
    m->m_pm_lsys_srv_fork.endpt = child_endpoint;
    return wrapper_result;
}

static void exercise_service_wrapper(void)
{
    endpoint_t ep = NONE;

    wrapper_result = EPERM;
    EXPECT(srv_fork_endpoint(12, 34, &ep) == EPERM && ep == NONE);
    wrapper_result = 23;
    EXPECT(srv_fork_endpoint(12, 34, &ep) == 23 && ep == child_endpoint);
    ep = NONE;
    wrapper_result = OK;
    EXPECT(srv_fork_endpoint(12, 34, &ep) == OK && ep == child_endpoint);
    EXPECT(srv_fork(12, 34) == OK);
    puts("PASS: actual libsys service fork wrapper preserves output on failure and returns endpoint to both branches");
}

int main(void)
{
    int active, pending, iteration;
    procs_in_use = 1;
    for (iteration = 0; iteration < 4; ++iteration)
        for (active = 0; active <= 1; ++active)
            for (pending = 0; pending <= 1; ++pending)
                exercise(active, pending);
    EXPECT(fork_calls == 16 && vfs_calls == 16 && procs_in_use == 17);
    exercise_service_refusal();
    exercise_service_success();
    exercise_service_wrapper();
    puts("PASS: actual PM ordinary fork keeps pending signals, timer queue and accounting local (16 ordinary cases)");
    return 0;
}
