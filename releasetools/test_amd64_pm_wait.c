/* Exercise the actual PM wait4 and wait_test functions with ordinary child
 * bookkeeping. No kernel, VM, VFS, signals or native IPC are simulated as
 * working; only an in-memory reply boundary is observed. */
#define _TABLE
#include "pm.h"
#include <sys/wait.h>
#include <sys/resource.h>
#include <signal.h>
#include "mproc.h"
#include <stdio.h>

static int replies, reply_slot, reply_result;

void reply(int slot, int result)
{
    ++replies;
    reply_slot = slot;
    reply_result = result;
}

/* A plain waitpid-style request has no rusage destination, trace notification
 * or signal dispatch. The fixture cannot satisfy those external operations. */
void panic(const char *fmt, ...)
{
    (void)fmt;
    __builtin_trap();
}
int sys_vircopy(endpoint_t src, vir_bytes sv, endpoint_t dst, vir_bytes dv,
    phys_bytes bytes, int flags)
{
    (void)src; (void)sv; (void)dst; (void)dv; (void)bytes; (void)flags;
    __builtin_trap();
}
void set_rusage_times(struct rusage *usage, clock_t user, clock_t system)
{
    (void)usage; (void)user; (void)system;
    __builtin_trap();
}
void sig_proc(struct mproc *proc, int signo, int trace, int ksig)
{
    (void)proc; (void)signo; (void)trace; (void)ksig;
    __builtin_trap();
}

#define CHECK(expr) do { if (!(expr)) { \
    printf("PM wait bookkeeping failed at line %d\n", __LINE__); return 1; \
} } while (0)

static void clear_fixture(pid_t group)
{
    memset(mproc, 0, sizeof(mproc));
    memset(&m_in, 0, sizeof(m_in));
    who_p = 8;
    mp = &mproc[who_p];
    mp->mp_flags = IN_USE;
    mp->mp_pid = 10;
    mp->mp_procgrp = group;
    procs_in_use = 1;
    replies = 0;
    reply_slot = 0;
    reply_result = 0;
}

static struct mproc *child(int slot, pid_t pid, pid_t group, unsigned flags)
{
    struct mproc *p = &mproc[slot];
    p->mp_parent = who_p;
    p->mp_tracer = NO_TRACER;
    p->mp_flags = IN_USE | flags;
    p->mp_pid = pid;
    p->mp_procgrp = group;
    ++procs_in_use;
    return p;
}

static int wait_for(pid_t selector, int options)
{
    m_in.m_lc_pm_wait4.pid = selector;
    m_in.m_lc_pm_wait4.options = options;
    m_in.m_lc_pm_wait4.addr = 0;
    return do_wait4();
}

int main(void)
{
    struct mproc *same, *other;
    unsigned int i;
    const unsigned char exits[] = {0, 1, 127, 128, 255};

    /* INIT and early shells may belong to group 1. waitpid(0) must not
     * accidentally become an any-child wait when another group exits. */
    clear_fixture(1);
    other = child(9, 20, 20, EXITING | ZOMBIE);
    same = child(10, 21, 1, 0);
    CHECK(wait_for(0, WNOHANG) == 0 && replies == 0);
    CHECK(other->mp_flags & ZOMBIE);
    CHECK(wait_for(0, 0) == SUSPEND && (mp->mp_flags & WAITING));
    CHECK(mp->mp_wpid == 0 && wait_test(mp, same) && !wait_test(mp, other));

    /* Explicit pid and group selectors must agree between immediate lookup
     * and deferred matching, and WNOHANG never consumes a running child. */
    clear_fixture(30);
    same = child(9, 31, 30, 0);
    other = child(10, 32, 32, 0);
    CHECK(wait_for(31, WNOHANG) == 0 && replies == 0);
    CHECK(wait_for(31, 0) == SUSPEND && wait_test(mp, same));
    CHECK(!wait_test(mp, other));
    mp->mp_flags &= ~WAITING;
    CHECK(wait_for(0, 0) == SUSPEND && mp->mp_wpid == -30);
    CHECK(wait_test(mp, same) && !wait_test(mp, other));
    mp->mp_flags &= ~WAITING;
    CHECK(wait_for(-30, 0) == SUSPEND && wait_test(mp, same));
    CHECK(!wait_test(mp, other));
    mp->mp_flags &= ~WAITING;
    CHECK(wait_for(-1, 0) == SUSPEND && wait_test(mp, same));
    CHECK(wait_test(mp, other));
    mp->mp_flags &= ~WAITING;
    CHECK(wait_for(99, WNOHANG) == ECHILD && replies == 0);

    /* Normal exit statuses occupy exactly one byte in the conventional
     * wait status word. Reaping performs accounting once and releases the
     * PM slot only after VFS/event cleanup is no longer pending. */
    for (i = 0; i < sizeof(exits); ++i) {
        clear_fixture(1);
        same = child(9, 41, 1, EXITING | ZOMBIE);
        same->mp_exitstatus = exits[i];
        same->mp_child_utime = 7;
        same->mp_child_stime = 3;
        CHECK(wait_for(41, 0) == SUSPEND && replies == 1);
        CHECK(reply_slot == who_p && reply_result == 41);
        CHECK(mp->mp_reply.m_pm_lc_wait4.status == (int)exits[i] * 256);
        CHECK(WIFEXITED(mp->mp_reply.m_pm_lc_wait4.status));
        CHECK(WEXITSTATUS(mp->mp_reply.m_pm_lc_wait4.status) == exits[i]);
        CHECK(!same->mp_flags && procs_in_use == 1);
        CHECK(mp->mp_child_utime == 7 && mp->mp_child_stime == 3);
        CHECK(wait_for(41, WNOHANG) == ECHILD && replies == 1);
    }

    clear_fixture(1);
    same = child(9, 42, 1, EXITING | ZOMBIE | VFS_CALL);
    same->mp_sigstatus = SIGABRT | WCOREFLAG;
    CHECK(wait_for(-1, 0) == SUSPEND && replies == 1);
    CHECK(mp->mp_reply.m_pm_lc_wait4.status == (SIGABRT | WCOREFLAG));
    CHECK(WIFSIGNALED(mp->mp_reply.m_pm_lc_wait4.status));
    CHECK(WTERMSIG(mp->mp_reply.m_pm_lc_wait4.status) == SIGABRT);
    CHECK(WCOREDUMP(mp->mp_reply.m_pm_lc_wait4.status));
    CHECK((same->mp_flags & (IN_USE | VFS_CALL | TOLD_PARENT)) ==
        (IN_USE | VFS_CALL | TOLD_PARENT));
    CHECK(!(same->mp_flags & ZOMBIE) && procs_in_use == 2);
    CHECK(wait_for(42, WNOHANG) == ECHILD && replies == 1);

    /* The parent may collect status while the final native exit is
     * queued behind an unrelated in-flight exec. The exact PM slot and
     * accounting must remain intact until the ordinary exit finalizer. */
    clear_fixture(1);
    same = child(9, 43, 1, EXITING | ZOMBIE | PROC_STOPPED |
        NATIVE_EXIT_PENDING);
    same->mp_endpoint = 9;
    same->mp_exitstatus = 3;
    same->mp_child_utime = 5;
    CHECK(wait_for(43, 0) == SUSPEND && replies == 1);
    CHECK(reply_result == 43 &&
        WEXITSTATUS(mp->mp_reply.m_pm_lc_wait4.status) == 3);
    CHECK((same->mp_flags & (IN_USE | NATIVE_EXIT_PENDING | TOLD_PARENT)) ==
        (IN_USE | NATIVE_EXIT_PENDING | TOLD_PARENT));
    CHECK(!(same->mp_flags & ZOMBIE) && procs_in_use == 2 &&
        same->mp_endpoint == 9 && same->mp_pid == 43);
    CHECK(mp->mp_child_utime == 5);
    CHECK(wait_for(43, WNOHANG) == ECHILD && replies == 1 &&
        procs_in_use == 2 && mp->mp_child_utime == 5);

    puts("PASS: actual PM wait4 selections, status, accounting, pending VFS and native final-exit bookkeeping");
    return 0;
}
