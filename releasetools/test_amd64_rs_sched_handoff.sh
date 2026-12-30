#!/bin/sh
# Exercise the exact native admission and result functions with inert records.
# This does not substitute for the completion QEMU run.
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' 0
trap 'exit 1' HUP INT TERM
cat >"$tmp/test.c" <<'C'
#include <assert.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#define RS_PROC_NR 2
#define VM_PROC_NR 8
#define PM_PROC_NR 4
#define SCHED_PROC_NR 3
#define INIT_PROC_NR 11
#define NR_BOOT_MODULES 12
#define USER_PRIV_ID (INIT_PROC_NR+4)
#define NR_SCHED_QUEUES 16
#define TASK_Q 0
#define USER_Q 7
#define SYS_PROC 1
#define ROOT_SYS_PROC 16
#define VFS_OPEN 20
#define VFS_FSTAT 21
#define VFS_READ 22
#define VFS_WRITE 23
#define RS_EDIT 30
#define RS_UP 31
#define RTS_RECEIVING 2
#define RTS_NO_QUANTUM 4
#define MF_NICED 8
#define SCHEDULING_START 10
#define SYS_SCHEDCTL 11
#define SYS_SCHEDULE 12
#define SYSTEM -2
#define EPERM -1
#define OK 0
typedef uintptr_t vir_bytes;
typedef struct { int endpoint,parent,maxprio,quantum; } mess_lsys_sched_scheduling_start;
typedef struct {
    int m_source,m_type;
    mess_lsys_sched_scheduling_start m_lsys_sched_scheduling_start;
    struct {int endpoint,flags;} m_lsys_krn_schedctl;
    struct {int endpoint,priority,quantum,cpu,niced;} m_lsys_krn_schedule;
} message;
struct priv {int s_id,s_proc_nr,s_flags,s_sig_mgr;};
struct proc {
    int p_nr,p_endpoint,p_rts_flags,p_getfrom_e,ready;
    unsigned p_cpu;
    struct priv *p_priv;
    struct proc *p_scheduler;
    uint64_t p_cpu_time_left;
    char p_priority;
    unsigned p_quantum_size_ms,p_misc_flags;
};
static struct proc procs[NR_BOOT_MODULES];
static struct priv privs[NR_BOOT_MODULES];
static message response;
static int response_valid,edit_active;
static struct {
    int schedule_pending,priv_target,priv_id,request_type,captured,owner;
    struct {int rss_scheduler,rss_priority,rss_quantum,rss_cpu;} start;
} boot_rs_start;
#define priv(p) ((p)->p_priv)
#define RTS_ISSET(p,f) ((p)->p_rts_flags&(f))
static int static_priv_id(int n) {return n+4;}
static struct priv *priv_addr(int n) {return &privs[n-4];}
static struct proc *proc_addr(int n) {return &procs[n];}
static struct proc *endpoint_lookup(int n) {
    for(int i=0;i<NR_BOOT_MODULES;i++) if(procs[i].p_endpoint==n) return &procs[i];
    return NULL;
}
static int amd64_boot_copy_ready(struct proc *p) {return p->ready && p->p_priv;}
static int boot_rs_edit_active(struct proc *p) {return p==proc_addr(RS_PROC_NR)&&edit_active;}
static int boot_rs_start_active(struct proc *p) {return boot_rs_edit_active(p);}
static int copy_msg_from_user(message *address,message *dst) {
    if(!response_valid || address!=&response)return EPERM;
    *dst=response;return OK;
}
C
awk '/^static inline int$/ {line=$0; if(getline<=0)exit 1; if($0~/^amd64_rs_edit_schedule_matches\(/){p=1;print line}} p{print} p&&/^}/{found=1;exit} END{if(!found)exit 1}' "$root/minix/kernel/arch/x86_64/include/native_rs_restrict.h" >> "$tmp/test.c"
awk '/^boot_rs_file_io\(/ {p=1;print "static int"} p{print} p&&/^}/{found=1;exit} END{if(!found)exit 1}' "$root/minix/kernel/arch/x86_64/boot_copy.c" >> "$tmp/test.c"
awk '/^boot_rs_edit_identity\(/ {p=1;print "static int"} p{print} p&&/^}/{found=1;exit} END{if(!found)exit 1}' "$root/minix/kernel/arch/x86_64/boot_copy.c" >> "$tmp/test.c"
awk '/^enum \{ RS_SCHED_PROVED=/ {p=1} p&&/^\/\* Only the ordinary fresh-start/ {p=0;found=1} p{print} END{if(!found)exit 1}' "$root/minix/kernel/arch/x86_64/boot_copy.c" >> "$tmp/test.c"
cat >>"$tmp/test.c" <<'C'
static struct proc *sched,*rs,*target;
static message start,ctl,run;
static void reset(void)
{
    memset(procs,0,sizeof(procs));
    memset(privs,0,sizeof(privs));
    memset(&boot_rs_start,0,sizeof(boot_rs_start));
    for(int i=0;i<NR_BOOT_MODULES;i++){
        procs[i].p_nr=procs[i].p_endpoint=i;
        procs[i].ready=1;
        procs[i].p_priv=&privs[i];
        privs[i]=(struct priv){static_priv_id(i),i,SYS_PROC,RS_PROC_NR};
    }
    sched=proc_addr(SCHED_PROC_NR);rs=proc_addr(RS_PROC_NR);target=proc_addr(7);
    rs->p_rts_flags=RTS_RECEIVING;rs->p_getfrom_e=sched->p_endpoint;
    edit_active=response_valid=1;response=(message){.m_source=SYSTEM,.m_type=OK};
    boot_rs_start.schedule_pending=RS_SCHED_PROVED;
    boot_rs_start.priv_target=target->p_endpoint;boot_rs_start.priv_id=priv(target)->s_id;
    boot_rs_start.start.rss_scheduler=sched->p_endpoint;
    boot_rs_start.start.rss_priority=7;boot_rs_start.start.rss_quantum=200;
    boot_rs_start.start.rss_cpu=-1;
    start=(message){.m_source=RS_PROC_NR,.m_type=SCHEDULING_START,
        .m_lsys_sched_scheduling_start={7,RS_PROC_NR,7,200}};
    ctl=(message){.m_type=SYS_SCHEDCTL,.m_lsys_krn_schedctl={7,0}};
    run=(message){.m_type=SYS_SCHEDULE,.m_lsys_krn_schedule={7,7,200,0,0}};
}
static void deliver(void)
{
    boot_rs_sched_delivery(sched,&start);
    assert(boot_rs_start.schedule_pending==RS_SCHED_DELIVERED);
}
static void claim(void)
{
    deliver();
    assert(boot_rs_sched_claim(sched,target,&ctl)==OK);
    target->p_scheduler=sched;
    boot_rs_sched_result(sched,&ctl,(vir_bytes)&response);
    assert(boot_rs_start.schedule_pending==RS_SCHED_CLAIMED);
}
int main(void)
{
    reset();priv(rs)->s_flags|=ROOT_SYS_PROC;
    assert(boot_rs_file_io(rs,VFS_OPEN) && boot_rs_file_io(rs,VFS_FSTAT) &&
        boot_rs_file_io(rs,VFS_READ));
    assert(!boot_rs_file_io(rs,VFS_WRITE) && !boot_rs_file_io(target,VFS_READ));
    edit_active=0;assert(!boot_rs_file_io(rs,VFS_READ));
    reset();assert(boot_rs_edit_identity(target));
    target=proc_addr(INIT_PROC_NR);
    boot_rs_start.priv_target=target->p_endpoint;
    boot_rs_start.priv_id=USER_PRIV_ID;
    priv(target)->s_flags=0;priv(target)->s_sig_mgr=PM_PROC_NR;
    target->p_scheduler=sched;
    assert(boot_rs_edit_identity(target) && !boot_static_sched_service(target));
    priv(target)->s_sig_mgr=RS_PROC_NR;assert(!boot_rs_edit_identity(target));
    priv(target)->s_sig_mgr=PM_PROC_NR;target->p_scheduler=NULL;
    assert(!boot_rs_edit_identity(target));
    reset();assert(boot_rs_sched_claim(sched,target,&ctl)==EPERM);
    boot_rs_start.schedule_pending=0;boot_rs_sched_delivery(sched,&start);
    assert(boot_rs_sched_claim(sched,target,&ctl)==EPERM);
    reset();start.m_source=1;boot_rs_sched_delivery(sched,&start);
    assert(boot_rs_sched_claim(sched,target,&ctl)==EPERM);
    reset();start.m_lsys_sched_scheduling_start.parent=1;boot_rs_sched_delivery(sched,&start);
    assert(!boot_rs_start.schedule_pending);
    reset();start.m_lsys_sched_scheduling_start.quantum++;boot_rs_sched_delivery(sched,&start);
    assert(!boot_rs_start.schedule_pending);
    reset();rs->p_getfrom_e=1;boot_rs_sched_delivery(sched,&start);
    assert(!boot_rs_start.schedule_pending);
    reset();target->p_endpoint+=100;boot_rs_sched_delivery(sched,&start);
    assert(!boot_rs_start.schedule_pending);
    reset();priv(target)->s_id++;boot_rs_sched_delivery(sched,&start);
    assert(!boot_rs_start.schedule_pending);
    reset();target->p_scheduler=proc_addr(1);boot_rs_sched_delivery(sched,&start);
    assert(!boot_rs_start.schedule_pending);
    reset();deliver();ctl.m_lsys_krn_schedctl.flags=1;
    assert(boot_rs_sched_claim(sched,target,&ctl)==EPERM);
    reset();deliver();assert(boot_rs_sched_claim(proc_addr(1),target,&ctl)==EPERM);
    assert(boot_rs_sched_claim(sched,proc_addr(6),&ctl)==EPERM);
    reset();deliver();boot_rs_sched_result(sched,&ctl,(vir_bytes)&response);
    assert(!boot_rs_start.schedule_pending); /* OK alone is insufficient */
    reset();claim();run.m_lsys_krn_schedule.priority++;
    assert(!boot_rs_sched_initial(sched,target,&run));
    reset();claim();run.m_lsys_krn_schedule.quantum++;
    assert(!boot_rs_sched_initial(sched,target,&run));
    reset();claim();run.m_lsys_krn_schedule.cpu++;
    assert(!boot_rs_sched_initial(sched,target,&run));
    reset();claim();run.m_lsys_krn_schedule.cpu=-1;
    assert(!boot_rs_sched_initial(sched,target,&run));
    reset();claim();boot_rs_start.start.rss_quantum=-1;
    run.m_lsys_krn_schedule.quantum=-1;
    assert(!boot_rs_sched_initial(sched,target,&run));
    reset();claim();assert(boot_rs_sched_initial(sched,target,&run));
    boot_rs_sched_result(sched,&run,(vir_bytes)&response);
    assert(boot_rs_start.schedule_pending==RS_SCHED_CLAIMED);
    target->p_priority=7;target->p_quantum_size_ms=200;target->p_cpu_time_left=1;
    target->p_rts_flags=RTS_NO_QUANTUM;
    boot_rs_sched_result(sched,&run,(vir_bytes)&response);
    assert(boot_rs_start.schedule_pending==RS_SCHED_CLAIMED);
    target->p_rts_flags=0;response.m_type=EPERM;
    boot_rs_sched_result(sched,&run,(vir_bytes)&response);
    assert(boot_rs_start.schedule_pending==RS_SCHED_CLAIMED);
    response.m_type=OK;boot_rs_sched_result(sched,&run,(vir_bytes)&response);
    assert(!boot_rs_start.schedule_pending && target->p_scheduler==sched);
    assert(boot_rs_sched_claim(sched,target,&ctl)==EPERM);
    puts("PASS: native RS/SCHED service handoff identity, provenance and actual scheduling state");
}
C
${CC:-cc} -std=c17 -Wall -Wextra -Werror "$tmp/test.c" -o "$tmp/test"
"$tmp/test"
