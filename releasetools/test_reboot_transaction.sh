#!/bin/sh
# Exercise the real PM and VFS reboot orchestration with controlled IPC,
# stop, sync and unmount outcomes; this is not a hardware reboot test.
set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cat > "$work/pm.c" <<'C'
#include <assert.h>
#include <errno.h>
#include <signal.h>
#include <stdio.h>
#include <string.h>
#define OK 0
#define SUSPEND (-999)
#define SUPER_USER 0
#define VFS_PROC_NR 1
#define INIT_PROC_NR 2
#define VFS_CALL 1
#define EVENT_CALL 2
#define EXITING 4
#define PROC_STOPPED 8
#define TRACE_STOPPED 16
#define TRACE_EXIT 32
#define FALSE 0
#define RB_POWERDOWN 0x808
#define VFS_PM_REBOOT_PREPARE 12
#define VFS_PM_REBOOT_PREPARE_REPLY 112
#define VFS_PM_REBOOT 10
#define VFS_PM_REBOOT_REPLY 110
#define RTCDEV_PWR_OFF 20
typedef int endpoint_t;
typedef struct {int m_type, VFS_PM_ENDPT; struct {int how;} m_lc_pm_reboot;} message;
struct mproc {int mp_effuid, mp_flags; endpoint_t mp_endpoint;};
static struct mproc mproc[4], *mp;
static message m_in;
static int sends, last_type, stops, kills, aborts, replies, reply_status;
static int restarted, stop_status, abort_status, rtc_calls;
static void tell_vfs(struct mproc *p,message *m) {
    assert(!(p->mp_flags & VFS_CALL));
    assert(m->VFS_PM_ENDPT==103);
    assert(p==&mproc[m->m_type==VFS_PM_REBOOT_PREPARE?3:1]);
    p->mp_flags|=VFS_CALL; sends++; last_type=m->m_type;
}
static int pm_isokendpt(endpoint_t ep,int *p) {
    if(ep!=mproc[3].mp_endpoint)return ESRCH;
    *p=3; return OK;
}
static int sys_stop(int ep) {assert(ep==INIT_PROC_NR); stops++;return stop_status;}
static int check_sig(int pid,int sig,int ksig) {
    assert(pid==-1 && sig==SIGKILL && !ksig && mp==&mproc[3]); kills++;
    return SUSPEND;
}
static void reply(int p,int status) {assert(p==3);replies++;reply_status=status;}
static void restart_sigs(struct mproc *p) {assert(p==&mproc[3]);restarted++;}
static int sys_abort(int how) {assert(how==RB_POWERDOWN);aborts++;return abort_status;}
static int ds_retrieve_label_endpt(const char *s,endpoint_t *ep) {
    assert(!strcmp(s,"readclock.drv")); *ep=4;return OK;
}
static int _taskcall(endpoint_t ep,int type,message *m) {
    assert(ep==4 && type==RTCDEV_PWR_OFF && !m->m_type);rtc_calls++;return OK;
}
C
awk '/^static enum \{ REBOOT_IDLE/{p=1} p&&/^\/\*===/{exit} p{print}' minix/servers/pm/misc.c >> "$work/pm.c"
cat >> "$work/pm.c" <<'C'
static void reset(void) {
    reboot_state=REBOOT_IDLE; memset(mproc,0,sizeof(mproc));
    mproc[3].mp_endpoint=103; mp=&mproc[3]; m_in.m_lc_pm_reboot.how=RB_POWERDOWN;
    sends=last_type=stops=kills=aborts=replies=reply_status=restarted=0;
    stop_status=abort_status=rtc_calls=0;
}
static void begin(void) {
    assert(do_reboot()==SUSPEND && sends==1 && last_type==VFS_PM_REBOOT_PREPARE);
    assert(mproc[3].mp_flags==VFS_CALL && !stops && !kills && !aborts && !rtc_calls);
    assert(do_reboot()==EBUSY); mp=&mproc[1];
}
static void prepare(int status) {pm_reboot_reply(VFS_PM_REBOOT_PREPARE_REPLY,103,status);}
static void commit(int status) {pm_reboot_reply(VFS_PM_REBOOT_REPLY,103,status);}
int main(void) {
    reset(); mp->mp_effuid=1; assert(do_reboot()==EPERM && !sends);
    reset(); begin(); commit(OK); assert(!stops && !kills && !aborts);
    pm_reboot_reply(VFS_PM_REBOOT_PREPARE_REPLY,104,OK); assert(!stops);
    prepare(EIO); assert(reboot_state==REBOOT_IDLE && replies==1 && reply_status==EIO && restarted==1);
    assert(!stops && !kills && !aborts && !rtc_calls && !mproc[3].mp_flags);
    reset(); begin(); stop_status=EPERM; prepare(OK);
    assert(stops==1 && !kills && !aborts && replies==1 && reply_status==EPERM);
    reset(); begin(); mproc[3].mp_flags|=PROC_STOPPED; prepare(OK);
    assert(!stops && !kills && replies==1 && reply_status==EINTR && restarted==1);
    reset(); begin(); mproc[3].mp_endpoint=203; prepare(OK);
    assert(!stops && !kills && !replies && reboot_state==REBOOT_IDLE);
    reset(); begin(); prepare(OK);
    assert(stops==1 && kills==1 && !aborts && !rtc_calls && mp==&mproc[1]);
    assert(sends==2 && last_type==VFS_PM_REBOOT && mproc[1].mp_flags==VFS_CALL);
    prepare(OK); assert(sends==2 && stops==1);
    commit(EIO); assert(reboot_state==REBOOT_TERMINAL && !aborts && !rtc_calls && !mproc[1].mp_flags);
    commit(OK); assert(!aborts && !rtc_calls);
    reset(); begin(); prepare(OK); commit(OK); assert(aborts==1 && rtc_calls==1);
    commit(OK); assert(aborts==1 && rtc_calls==1);
    puts("PASS: actual PM reboot status, identity, interruption, stop and final abort ordering");
}
C
cat > "$work/vfs.c" <<'C'
#include <assert.h>
#include <errno.h>
#include <stdio.h>
#include <string.h>
#include <sys/types.h>
#define OK 0
#define NO_DEV ((dev_t)0)
#define NONE (-1)
#define NR_MNTS 3
#define NR_PROCS 3
#define PM_PROC_NR 0
#define VFS_PM_REBOOT_PREPARE 12
#define VFS_PM_REBOOT_PREPARE_REPLY 112
#define VFS_PM_REBOOT 10
#define VFS_PM_REBOOT_REPLY 110
typedef struct {int m_type, VFS_PM_ENDPT, VFS_PM_STATUS;} message;
struct fproc {int fp_endpoint;};
struct vmnt {dev_t m_dev; int m_fs_e; const char *m_label;};
static struct vmnt vmnt[NR_MNTS];
static struct fproc fproc[NR_PROCS], *fp;
static message job_m_in, result;
#define job_call_nr job_m_in.m_type
static int sync_calls, sync_fail, frees, checks, sends, unmount_fail, unmount_calls;
static int busy_all;
static int do_sync(void) {return ++sync_calls==sync_fail?EIO:OK;}
static struct vmnt *find_vmnt(int ep) {return ep==2?&vmnt[1]:NULL;}
static void worker_set_proc(struct fproc *p) {fp=p;}
static void lock_proc(struct fproc *p) {(void)p;}
static void unlock_proc(struct fproc *p) {(void)p;}
static void free_proc(int flags) {assert(!flags);frees++;}
static int ipc_send(int ep,message *m) {assert(ep==PM_PROC_NR);result=*m;sends++;return OK;}
#define panic(...) assert(0)
static void check_vnode_locks(void) {checks++;}
static void check_vmnt_locks(void) {checks++;}
static void check_filp_locks(void) {checks++;}
static void check_bsf_lock(void) {checks++;}
static int unmount(dev_t dev,char *label) {
    assert(!label && dev>=1 && dev<=3);unmount_calls++;
    if (busy_all || (dev==1 && vmnt[1].m_dev)) return EBUSY;
    if ((int)dev==unmount_fail) return EIO;
    vmnt[dev-1].m_dev=NO_DEV;return OK;
}
C
awk '/^int unmount_all\(int final\)/{p=1} p{print} p&&/^}/{found=1;exit} END{if(!found)exit 1}' minix/servers/vfs/mount.c >> "$work/vfs.c"
awk '/^pm_reboot\(void\)/{print "void";p=1} p{print} p&&/^}/{found=1;exit} END{if(!found)exit 1}' minix/servers/vfs/misc.c >> "$work/vfs.c"
cat >> "$work/vfs.c" <<'C'
static void reset(int type) {
    sync_calls=sync_fail=frees=checks=sends=unmount_calls=unmount_fail=busy_all=0;
    for(int i=0;i<NR_MNTS;i++)vmnt[i]=(struct vmnt){(dev_t)i+1,i+5,"test"};
    for(int i=0;i<NR_PROCS;i++)fproc[i].fp_endpoint=i;
    fp=&fproc[0]; job_m_in=(message){type,103,0};
}
int main(void) {
    reset(VFS_PM_REBOOT_PREPARE); pm_reboot();
    assert(sync_calls==1 && !frees && !unmount_calls && sends==1 && result.VFS_PM_ENDPT==103);
    assert(result.m_type==VFS_PM_REBOOT_PREPARE_REPLY && result.VFS_PM_STATUS==OK);
    reset(VFS_PM_REBOOT_PREPARE);sync_fail=1;pm_reboot();
    assert(result.VFS_PM_STATUS==EIO && !frees && !unmount_calls);
    reset(VFS_PM_REBOOT);sync_fail=1;pm_reboot();
    assert(result.VFS_PM_STATUS==EIO && !frees && !unmount_calls);
    reset(VFS_PM_REBOOT);sync_fail=2;pm_reboot();
    assert(result.VFS_PM_STATUS==EIO && frees==2 && !unmount_calls);
    reset(VFS_PM_REBOOT);unmount_fail=2;pm_reboot();
    assert(result.VFS_PM_STATUS==EIO && vmnt[1].m_dev==2 && frees==2 && !checks);
    reset(VFS_PM_REBOOT);busy_all=1;pm_reboot();
    assert(result.VFS_PM_STATUS==EBUSY && unmount_calls==6 && !checks);
    reset(VFS_PM_REBOOT);sync_fail=3;pm_reboot();
    assert(result.VFS_PM_STATUS==EIO && !checks);
    reset(VFS_PM_REBOOT);pm_reboot();
    assert(result.m_type==VFS_PM_REBOOT_REPLY && result.VFS_PM_STATUS==OK);
    assert(sync_calls==3 && frees==5 && unmount_calls==4 && checks==4 && sends==1);
    reset(VFS_PM_REBOOT);assert(unmount_all(1)==OK && checks==4 && unmount_calls==4);
    puts("PASS: actual VFS reboot preparation, sync, busy mount retry and final status");
}
C
for t in pm vfs; do
    "${CC:-cc}" -std=c17 -Wall -Wextra -Werror "$work/$t.c" -o "$work/$t"
    "$work/$t"
done
