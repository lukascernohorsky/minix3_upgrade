#!/bin/sh
# Actual PM ordinary fork metadata preparation, with inert VM/VFS adapters.
set -eu
root=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
trap 'exit 1' HUP INT TERM
cat > "$tmp/test.c" <<'C'
#include <assert.h>
#include <errno.h>
#include <stddef.h>
#include <stdlib.h>
#include <stdio.h>
#include <string.h>
typedef int pid_t, endpoint_t;
#define NR_PROCS 8
#define LAST_FEW 2
#define NR_ITIMERS 3
#define NONE (-1)
#define NO_EVENTSUB (-1)
#define NO_TRACER (-1)
#define SCHED_PROC_NR 3
#define IN_USE 1
#define PRIV_PROC 2
#define DELAY_CALL 4
#define TAINTED 8
#define WAITING 16
#define ALARM_ON 32
#define VFS_CALL 64
#define TO_TRACEFORK 1
#define SIGSTOP 17
#define TRUE 1
#define FALSE 0
#define VFS_PM_FORK 42
#define OK 0
#define SUSPEND (-999)
typedef struct { int m_type, VFS_PM_ENDPT, VFS_PM_PENDPT, VFS_PM_CPID;
 int VFS_PM_REUID, VFS_PM_REGID; } message;
struct timer { void *tmr_next, *tmr_func; int tmr_exp_time, tmr_arg; };
struct mproc {
 unsigned mp_flags, mp_trace_flags;
 int mp_eventsub, mp_pid, mp_endpoint, mp_started, mp_parent, mp_tracer;
 int mp_realuid, mp_effuid, mp_svuid, mp_realgid, mp_effgid, mp_svgid;
 int mp_scheduler, mp_child_utime, mp_child_stime, mp_exitstatus, mp_sigstatus;
 int mp_sigpending, mp_ksigpending, mp_sigtrace, mp_sigmask;
 int *mp_sigact; struct timer mp_timer; int mp_interval[NR_ITIMERS];
};
static struct mproc mproc[NR_PROCS], saved[NR_PROCS], *mp;
static int mpsigact[NR_PROCS][4], saved_sigact[NR_PROCS][4];
static int who_p, procs_in_use, vm_status, slot_seen, vm_calls, vfs_calls, ticks, pids;
static int cleared, timer_init;
static void panic(const char *msg, ...) { (void)msg; abort(); }
static int sigemptyset(int *s) { *s=0; ++cleared; return 0; }
static void tmr_inittimer(struct timer *t) {
 t->tmr_next=t->tmr_func=NULL; ++timer_init;
}
static int vm_fork(endpoint_t parent, int slot, endpoint_t *child) {
 assert(parent==mp->mp_endpoint && slot>=0 && slot<NR_PROCS);
 assert(memcmp(mproc,saved,sizeof(saved))==0);
 assert(memcmp(mpsigact,saved_sigact,sizeof(saved_sigact))==0);
 assert(procs_in_use==1 && !ticks && !pids && !vfs_calls);
 assert(timer_init==1 && cleared==(mp->mp_trace_flags&TO_TRACEFORK?2:3));
 ++vm_calls; slot_seen=slot;
 if(vm_status!=OK) return vm_status;
 *child=100+slot; return OK;
}
static int getticks(void) { ++ticks; return 123; }
static pid_t get_free_pid(void) { ++pids; return 456; }
static void tell_vfs(struct mproc *p, message *m) {
 assert(p==&mproc[slot_seen] && m->m_type==VFS_PM_FORK &&
 m->VFS_PM_ENDPT==p->mp_endpoint && m->VFS_PM_PENDPT==mp->mp_endpoint &&
 m->VFS_PM_CPID==p->mp_pid && m->VFS_PM_REUID==-1 && m->VFS_PM_REGID==-1);
 ++vfs_calls; p->mp_flags|=VFS_CALL;
}
static int traces;
static void sig_proc(struct mproc *p,int sig,int trace,int ksig) {
 assert(p==&mproc[slot_seen] && sig==SIGSTOP && trace && !ksig); ++traces;
}
C
for name in prepare_native_user_fork do_fork; do
    awk -v n="$name" '$0 ~ "^" n "\\(" {print (n=="do_fork" ? "int" : "static void");p=1;c++} p{print} p&&/^}/{exit} END{if(c!=1)exit 1}' "$root/minix/servers/pm/forkexit.c" >> "$tmp/test.c"
done
cat >> "$tmp/test.c" <<'C'
static void reset(int trace) {
 memset(mproc,0,sizeof(mproc)); memset(mpsigact,0,sizeof(mpsigact));
 who_p=0; procs_in_use=1; mp=&mproc[who_p];
 mp->mp_flags=IN_USE|DELAY_CALL|TAINTED|WAITING|ALARM_ON;
 mp->mp_eventsub=NO_EVENTSUB; mp->mp_endpoint=77; mp->mp_pid=99;
 mp->mp_realuid=mp->mp_effuid=mp->mp_svuid=1001;
 mp->mp_realgid=mp->mp_effgid=mp->mp_svgid=1001;
 mp->mp_scheduler=7; mp->mp_tracer=trace?5:NO_TRACER;
 mp->mp_trace_flags=trace?TO_TRACEFORK:0;
 mp->mp_child_utime=17; mp->mp_child_stime=19;
 mp->mp_exitstatus=8; mp->mp_sigstatus=9;
 mp->mp_sigpending=3; mp->mp_ksigpending=4; mp->mp_sigtrace=5; mp->mp_sigmask=6;
 mp->mp_sigact=mpsigact[who_p]; mp->mp_sigact[0]=42;
 mp->mp_timer.tmr_next=&mp->mp_timer; mp->mp_timer.tmr_func=mp;
 mp->mp_interval[1]=25;
 memcpy(saved,mproc,sizeof(saved)); memcpy(saved_sigact,mpsigact,sizeof(saved_sigact));
 vm_calls=vfs_calls=ticks=pids=cleared=timer_init=traces=0;
}
int main(void) {
 for(int trace=0;trace<2;++trace) {
  reset(trace); vm_status=ENOMEM;
  assert(do_fork()==ENOMEM && vm_calls==1 && procs_in_use==1);
  assert(memcmp(mproc,saved,sizeof(saved))==0);
  assert(memcmp(mpsigact,saved_sigact,sizeof(saved_sigact))==0);
  reset(trace); vm_status=OK;
  assert(do_fork()==SUSPEND && vm_calls==1 && vfs_calls==1 && procs_in_use==2);
  assert(ticks==1 && pids==1 && traces==trace);
  assert(memcmp(mp,&saved[who_p],sizeof(*mp))==0);
  struct mproc *p=&mproc[slot_seen];
  assert(p->mp_flags==(IN_USE|DELAY_CALL|TAINTED|VFS_CALL));
  assert(p->mp_pid==456 && p->mp_endpoint==100+slot_seen && p->mp_started==123);
  assert(p->mp_parent==who_p && p->mp_scheduler==7);
  assert(p->mp_realuid==1001 && p->mp_effuid==1001 && p->mp_svuid==1001);
  assert(p->mp_realgid==1001 && p->mp_effgid==1001 && p->mp_svgid==1001);
  assert(!p->mp_child_utime && !p->mp_child_stime && !p->mp_exitstatus && !p->mp_sigstatus);
  assert(!p->mp_sigpending && !p->mp_ksigpending && p->mp_sigmask==6);
  assert(p->mp_sigtrace==(trace?5:0) && p->mp_tracer==(trace?5:NO_TRACER));
  assert(p->mp_sigact==mpsigact[slot_seen] && p->mp_sigact[0]==42);
  assert(!p->mp_timer.tmr_next && !p->mp_timer.tmr_func && !p->mp_interval[1]);
 }
 puts("PASS: actual PM ordinary fork prepares metadata before VM and preserves rollback/accounting");
 return 0;
}
C
san=
case ${PM_FORK_UBSAN:-0} in
0);;
1) san='-fsanitize=undefined -fno-sanitize-recover=all';;
*) exit 2;;
esac
"${CC:-cc}" -std=c17 -Wall -Wextra -Werror $san "$tmp/test.c" -o "$tmp/test"
"$tmp/test"
