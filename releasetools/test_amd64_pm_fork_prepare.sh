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
#include <limits.h>
#include <stddef.h>
#include <stdlib.h>
#include <stdio.h>
#include <string.h>
typedef int pid_t, endpoint_t;
typedef unsigned uid_t, gid_t;
#define NR_PROCS 8
#define NR_BOOT_MODULES 3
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
#define EXITING 128
#define TO_TRACEFORK 1
#define SIGSTOP 17
#define TRUE 1
#define FALSE 0
#define VFS_PM_FORK 42
#define VFS_PM_SRV_FORK 43
#define RS_PROC_NR 2
#define VM_PROC_NR 3
#define VM_PROCCTL 44
#define VMPPARAM_NATIVE_RS_PM_IMAGE_CHECK 7
#define MINIX_NATIVE_RS_RELEASE_MAX_PAGES 1024UL
struct minix_native_exec_stage { unsigned long words[6]; };
#define OK 0
#define SUSPEND (-999)
typedef struct { int m_type, VFS_PM_ENDPT, VFS_PM_PENDPT, VFS_PM_CPID;
 long m9_l1,m9_l2,m9_l3,m9_l4,m9_l5;
 long VMPCTL_WHO,VMPCTL_PARAM,VMPCTL_M1,VMPCTL_LEN,VMPCTL_FLAGS;
 int VFS_PM_REUID, VFS_PM_REGID;
 struct { uid_t uid; gid_t gid; } m_lsys_pm_srv_fork;
 struct { endpoint_t endpt; } m_pm_lsys_srv_fork;
} message;
static message m_in;
struct timer { void *tmr_next, *tmr_func; int tmr_exp_time, tmr_arg; };
struct mproc {
 unsigned mp_flags, mp_trace_flags;
 int mp_eventsub, mp_pid, mp_endpoint, mp_started, mp_parent, mp_tracer;
 uid_t mp_realuid, mp_effuid, mp_svuid;
 gid_t mp_realgid, mp_effgid, mp_svgid;
 int mp_scheduler, mp_child_utime, mp_child_stime, mp_exitstatus, mp_sigstatus;
 int mp_sigpending, mp_ksigpending, mp_sigtrace, mp_sigmask;
 int *mp_sigact; struct timer mp_timer; int mp_interval[NR_ITIMERS];
 message mp_reply;
};
static struct mproc mproc[NR_PROCS], saved[NR_PROCS], *mp;
static int mpsigact[NR_PROCS][4], saved_sigact[NR_PROCS][4];
static int who_e, who_p, procs_in_use, vm_status, slot_seen, vm_calls, vfs_calls, ticks, pids;
static int cleared, timer_init;
static int check_calls, check_result, check_echo, check_pages;
static int _taskcall(int dst,int call,message *m)
{
 assert(dst==VM_PROC_NR && call==VM_PROCCTL && m->VMPCTL_WHO==RS_PROC_NR &&
    m->VMPCTL_PARAM==VMPPARAM_NATIVE_RS_PM_IMAGE_CHECK &&
    m->VMPCTL_M1==7 && m->VMPCTL_LEN==sizeof(struct minix_native_exec_stage) &&
    m->VMPCTL_FLAGS>=NR_BOOT_MODULES && m->VMPCTL_FLAGS<NR_PROCS);
 assert(!(mproc[m->VMPCTL_FLAGS].mp_flags&IN_USE) && !vm_calls && !vfs_calls && !pids);
 ++check_calls;
 if(!check_echo) {
     m->VMPCTL_M1=m->VMPCTL_FLAGS=0;
     m->VMPCTL_LEN=check_pages;
 }
 return check_result;
}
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
static void reply(int slot,int result) { (void)slot; (void)result; abort(); }
static int traces;
static void sig_proc(struct mproc *p,int sig,int trace,int ksig) {
 assert(p==&mproc[slot_seen] && sig==SIGSTOP && trace && !ksig); ++traces;
}
C
sed -n '/^static struct mproc native_service_fork_candidate;$/p' "$root/minix/servers/pm/forkexit.c" >> "$tmp/test.c"
for name in prepare_native_user_fork prepare_native_service_fork native_rs_caller_valid native_rs_find_slot do_fork do_srv_fork do_native_rs_preflight do_native_rs_image_check; do
    awk -v n="$name" '$0 ~ "^" n "\\(" {print (n=="do_fork" || n=="do_srv_fork" || (n=="do_native_rs_preflight" || n=="do_native_rs_image_check") ? "int" : (n=="native_rs_caller_valid" || n=="native_rs_find_slot" ? "static int" : "static void"));p=1;c++} p{print} p&&/^}/{exit} END{if(c!=1)exit 1}' "$root/minix/servers/pm/forkexit.c" >> "$tmp/test.c"
done
cat >> "$tmp/test.c" <<'C'
static void reset(int trace) {
 memset(mproc,0,sizeof(mproc)); memset(mpsigact,0,sizeof(mpsigact));
 who_e=who_p=0; procs_in_use=1; mp=&mproc[who_p];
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
 check_calls=check_echo=0; check_result=ENOTSUP; check_pages=3;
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
 /* Native service path: no successful privileged fork is simulated.
  * Compare the private metadata to the established ordinary field
  * expectations, then exercise only the existing authorized refusal. */
 for(int trace=0;trace<2;++trace) {
  reset(trace);
  who_e=who_p=RS_PROC_NR;
  mproc[who_p]=*mp; memset(mp,0,sizeof(*mp)); mp=&mproc[who_p];
  mp->mp_endpoint=RS_PROC_NR; mp->mp_flags|=PRIV_PROC;
  struct mproc candidate={0};
  prepare_native_service_fork(&candidate,mp,who_p,1002,1003);
  assert(candidate.mp_endpoint==NONE && !candidate.mp_pid && !candidate.mp_started && !candidate.mp_sigact);
  assert(candidate.mp_flags==(IN_USE|PRIV_PROC|DELAY_CALL));
  assert(candidate.mp_realuid==1002 && candidate.mp_effuid==1002 && candidate.mp_svuid==1002);
  assert(candidate.mp_realgid==1003 && candidate.mp_effgid==1003 && candidate.mp_svgid==1003);
  assert(candidate.mp_parent==who_p && candidate.mp_scheduler==7);
  assert(candidate.mp_tracer==(trace?5:NO_TRACER) && candidate.mp_sigtrace==(trace?5:0));
  assert(!candidate.mp_child_utime && !candidate.mp_child_stime && !candidate.mp_exitstatus && !candidate.mp_sigstatus);
  assert(!candidate.mp_sigpending && !candidate.mp_ksigpending && candidate.mp_sigmask==6);
  assert(!candidate.mp_timer.tmr_next && !candidate.mp_timer.tmr_func && !candidate.mp_interval[1]);
  memcpy(saved,mproc,sizeof(saved));
  memcpy(saved_sigact,mpsigact,sizeof(saved_sigact));
  for(int repeat=0;repeat<3;++repeat) {
   cleared=timer_init=vm_calls=vfs_calls=ticks=pids=traces=0;
   m_in.m_lsys_pm_srv_fork.uid=1002+repeat;
   m_in.m_lsys_pm_srv_fork.gid=1003+repeat;
   vm_status=ENOTSUP;
   assert(do_srv_fork()==ENOTSUP && vm_calls==1 && procs_in_use==1);
   assert(slot_seen>=NR_BOOT_MODULES);
   assert(memcmp(mproc,saved,sizeof(saved))==0);
   assert(memcmp(mpsigact,saved_sigact,sizeof(saved_sigact))==0);
   assert(!vfs_calls && !ticks && !pids && !traces);
   const unsigned char *scratch=(const unsigned char *)&native_service_fork_candidate;
   for(size_t n=0;n<sizeof(native_service_fork_candidate);++n) assert(!scratch[n]);
  }
 }
 reset(0);
 assert(do_srv_fork()==EPERM && !vm_calls && !cleared && !timer_init);
 /* The distinct validate-only entry has no VM call, no process
  * creation and no lasting reservation. The normal reply contains no
  * endpoint. Compare every live record apart from that reply. */
 reset(0); who_e=who_p=RS_PROC_NR;
 mproc[who_p]=*mp; memset(mp,0,sizeof(*mp)); mp=&mproc[who_p];
 mp->mp_endpoint=RS_PROC_NR; mp->mp_flags|=PRIV_PROC;
 memcpy(saved,mproc,sizeof(saved));
 memset(&saved[who_p].mp_reply,0,sizeof(saved[who_p].mp_reply));
 saved[who_p].mp_reply.m_pm_lsys_srv_fork.endpt=NONE;
 memcpy(saved_sigact,mpsigact,sizeof(saved_sigact));
 for(int repeat=0;repeat<3;++repeat) {
  m_in.m_lsys_pm_srv_fork.uid=1002+repeat;
  m_in.m_lsys_pm_srv_fork.gid=1003+repeat;
  assert(do_native_rs_preflight()==OK && procs_in_use==1);
  assert(!vm_calls && !vfs_calls && !ticks && !pids && !traces);
  assert(memcmp(mproc,saved,sizeof(saved))==0);
  assert(memcmp(mpsigact,saved_sigact,sizeof(saved_sigact))==0);
  const unsigned char *scratch=(const unsigned char *)&native_service_fork_candidate;
  for(size_t n=0;n<sizeof(native_service_fork_candidate);++n) assert(!scratch[n]);
 }
 who_e=1; assert(do_native_rs_preflight()==EPERM && !vm_calls);
 assert(do_srv_fork()==EPERM && !vm_calls);
 who_e=RS_PROC_NR; mp->mp_eventsub=1;
 assert(do_native_rs_preflight()==EINVAL && !vm_calls);
 assert(do_srv_fork()==EINVAL && !vm_calls);
 mp->mp_eventsub=NO_EVENTSUB;
 /* Available reserved slots cannot substitute for dynamic capacity. */
 for(int i=NR_BOOT_MODULES;i<NR_PROCS;i++) mproc[i].mp_flags=IN_USE;
 procs_in_use=NR_PROCS-NR_BOOT_MODULES+1;
 assert(do_native_rs_preflight()==EAGAIN && !vm_calls);
 assert(do_srv_fork()==EAGAIN && !vm_calls);
 procs_in_use=NR_PROCS;
 assert(do_native_rs_preflight()==EAGAIN && !vm_calls);
 procs_in_use=NR_PROCS-1;
 assert(do_native_rs_preflight()==EAGAIN && !vm_calls);
 /* Exact mediated ordinary image validation: PM selects a dynamic
  * slot but never publishes a process, PID or VFS record. */
 reset(0); who_e=who_p=RS_PROC_NR;
 mproc[who_p]=*mp; memset(mp,0,sizeof(*mp)); mp=&mproc[who_p];
 mp->mp_endpoint=RS_PROC_NR; mp->mp_flags|=PRIV_PROC;
 m_in.m9_l1=1002;m_in.m9_l2=1003;m_in.m9_l3=7;
 m_in.m9_l4=sizeof(struct minix_native_exec_stage);m_in.m9_l5=0;
 memcpy(saved,mproc,sizeof(saved));
 memset(&saved[who_p].mp_reply,0,sizeof(saved[who_p].mp_reply));
 saved[who_p].mp_reply.m9_l1=NONE;
 saved[who_p].mp_reply.m9_l2=3;
 assert(do_native_rs_image_check()==ENOTSUP && check_calls==1);
 assert(memcmp(mproc,saved,sizeof(saved))==0);
 assert(!vm_calls && !vfs_calls && !ticks && !pids);
 check_result=OK;
 assert(do_native_rs_image_check()==EIO && check_calls==2);
 assert(mp->mp_reply.m9_l1==NONE && !mp->mp_reply.m9_l2);
 check_result=ENOTSUP;check_echo=1;
 assert(do_native_rs_image_check()==EIO && check_calls==3);
 check_echo=0;check_pages=MINIX_NATIVE_RS_RELEASE_MAX_PAGES+1;
 assert(do_native_rs_image_check()==EIO && check_calls==4);
 m_in.m9_l5=1;
 assert(do_native_rs_image_check()==EINVAL && check_calls==4);
 m_in.m9_l5=0;who_e=1;
 assert(do_native_rs_image_check()==EPERM && check_calls==4);
 who_e=RS_PROC_NR;
 for(int i=NR_BOOT_MODULES;i<NR_PROCS;i++) mproc[i].mp_flags=IN_USE;
 assert(do_native_rs_image_check()==EAGAIN && check_calls==4);
 const unsigned char *scratch=(const unsigned char *)&native_service_fork_candidate;
 for(size_t n=0;n<sizeof(native_service_fork_candidate);++n) assert(!scratch[n]);
 puts("PASS: actual PM mediated RS image validation preserves candidate ownership and release receipt");
 puts("PASS: actual PM ordinary fork prepares metadata before VM and preserves rollback/accounting");
 puts("PASS: native RS-only fork prepares private metadata; authorized refusal leaves live records untouched");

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
