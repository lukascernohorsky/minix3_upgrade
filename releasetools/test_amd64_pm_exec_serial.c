/* Host model of the actual PM do_exec queue, using an inert VFS transport.
 * No native service or kernel access is made by this fixture. */
#include "pm.h"
#include "mproc.h"
#include <minix/boot_proc_count.h>
#include <minix/endpoint.h>
#include <string.h>
#include <libexec.h>
#include <minix/syslib.h>
#define CHECK(e) do { if (!(e)) return __LINE__; } while (0)
struct mproc mproc[NR_PROCS];
struct mproc *mp;
message m_in;
int who_e;
static struct exec_info newexec;
static unsigned metadata_copies;
static int metadata_copy_result;
int sys_vircopy(endpoint_t src,vir_bytes s,endpoint_t dst,vir_bytes t,phys_bytes n,int flags)
{
    if((src!=VFS_PROC_NR && src!=RS_PROC_NR) || dst!=SELF || s!=(vir_bytes)&newexec ||
        n!=sizeof(newexec) || flags) __builtin_trap();
    metadata_copies++;
    if (metadata_copy_result!=OK) return metadata_copy_result;
    memcpy((void *)t,&newexec,sizeof(newexec));
    return OK;
}
static message sent[6];
static unsigned count, exit_count;
static endpoint_t exited[4];
static unsigned exit_sent_count[4];
void exit_restart(struct mproc *rmp)
{
    if (exit_count>=4 || pm_native_exit_defer(rmp) ||
        (rmp->mp_flags&NATIVE_EXIT_PENDING)) __builtin_trap();
    exited[exit_count]=rmp->mp_endpoint;
    exit_sent_count[exit_count++]=count;
}
void panic(const char *msg,...) { (void)msg; __builtin_trap(); }
/* Rejected restart must not execute, signal, or reply to a target. */
int sys_exec(endpoint_t e,vir_bytes sp,vir_bytes name,vir_bytes pc,vir_bytes ps)
{(void)e;(void)sp;(void)name;(void)pc;(void)ps;__builtin_trap();}
int sys_kill(endpoint_t e,int sig){(void)e;(void)sig;__builtin_trap();}
int check_sig(pid_t p,int sig,int ksig){(void)p;(void)sig;(void)ksig;__builtin_trap();}
void reply(int slot,int result){(void)slot;(void)result;__builtin_trap();}
int pm_isokendpt(endpoint_t ep, int *slot)
{
    const int n=_ENDPOINT_P(ep);
    if (n<0 || n>=NR_PROCS || mproc[n].mp_endpoint!=ep ||
        !(mproc[n].mp_flags&IN_USE)) return EINVAL;
    *slot=n;
    return OK;
}
void tell_vfs(struct mproc *rmp,message *m)
{
    if (count>=6 || rmp->mp_flags&(VFS_CALL|EVENT_CALL)) __builtin_trap();
    sent[count++]=*m;
    rmp->mp_flags|=VFS_CALL;
}
static int stage_ids(unsigned slot,int suid,uid_t uid,gid_t gid)
{
    who_e=VFS_PROC_NR;memset(&newexec,0,sizeof(newexec));
    newexec.proc_e=mproc[slot].mp_endpoint;newexec.allow_setuid=suid;
    newexec.new_uid=uid;newexec.new_gid=gid;
    newexec.frame_len=64;newexec.stack_high=0x800000;
    strcpy(newexec.progname,"next");
    memset(&m_in,0,sizeof(m_in));m_in.m_lexec_pm_exec_new.endpt=mproc[slot].mp_endpoint;
    m_in.m_lexec_pm_exec_new.ptr=(vir_bytes)&newexec;
    return do_newexec();
}
static int stage(unsigned slot,int suid)
{
    return stage_ids(slot,suid,0,0);
}
static int submit(unsigned slot,uintptr_t token)
{
    mp=&mproc[slot];
    mp->mp_endpoint=slot;
    mp->mp_flags=IN_USE;
    memset(&m_in,0,sizeof(m_in));
    m_in.m_lc_pm_exec.name=token;
    m_in.m_lc_pm_exec.namelen=9;
    m_in.m_lc_pm_exec.frame=token+32;
    m_in.m_lc_pm_exec.framelen=64;
    m_in.m_lc_pm_exec.ps_str=token+96;
    return do_exec();
}
int main(void)
{
    const unsigned a=NR_BOOT_MODULES+1,b=a+1,c=b+1,d=c+1,e=d+1;
    mproc[d].mp_endpoint=d;
    mproc[d].mp_flags=IN_USE|EXITING|PROC_STOPPED|TOLD_PARENT;
    mproc[e].mp_endpoint=e;
    mproc[e].mp_flags=IN_USE|EXITING|PROC_STOPPED|ZOMBIE;
    CHECK(!pm_native_exit_defer(&mproc[d]));
    CHECK(submit(a,1000)==SUSPEND && count==1);
    strcpy(mproc[a].mp_name,"original");mproc[a].mp_frame_addr=1234;mproc[a].mp_frame_len=32;
    mproc[a].mp_svuid=7;mproc[a].mp_svgid=8;mproc[a].mp_effuid=12;mproc[a].mp_effgid=13;
    mproc[a].mp_flags|=TAINTED;
    /* Native metadata copy errors and stale endpoints must not panic PM
     * or modify the target. An exact VFS owner can retry after failure. */
    struct mproc original=mproc[a];
    metadata_copy_result=EFAULT;
    CHECK(stage(a,0)==EFAULT && metadata_copies==1);
    CHECK(!memcmp(&original,&mproc[a],sizeof original));
    metadata_copy_result=OK;
    m_in.m_lexec_pm_exec_new.endpt=_ENDPOINT(1,a);
    CHECK(do_newexec()==EINVAL && metadata_copies==1);
    who_e=RS_PROC_NR;m_in.m_lexec_pm_exec_new.endpt=a;
    CHECK(do_newexec()==EPERM && metadata_copies==1);
    /* Inert service record: a kernel denial of the metadata copy must
     * be returned to RS without changing the existing PM record. */
    const unsigned service=e+1;
    mproc[service].mp_endpoint=service;
    mproc[service].mp_flags=IN_USE|PRIV_PROC;
    mproc[service].mp_parent=RS_PROC_NR;
    struct mproc original_service=mproc[service];
    m_in.m_lexec_pm_exec_new.endpt=service;
    metadata_copy_result=EPERM;
    CHECK(do_newexec()==EPERM&&metadata_copies==2);
    CHECK(!memcmp(&original_service,&mproc[service],sizeof original_service));
    metadata_copy_result=OK;
    /* The copied metadata must name the same target, and must not
     * request credential changes for a service. */
    CHECK(do_newexec()==EINVAL&&metadata_copies==3);
    newexec.proc_e=service;newexec.allow_setuid=1;
    CHECK(do_newexec()==EINVAL&&metadata_copies==4);
    CHECK(!memcmp(&original_service,&mproc[service],sizeof original_service));
    memset(&m_in,0,sizeof m_in);m_in.m_rs_pm_exec_restart.endpt=service;
    CHECK(do_execrestart()==EPERM); /* no accepted newexec */
    m_in.m_rs_pm_exec_restart.endpt=_ENDPOINT(1,service);
    CHECK(do_execrestart()==EINVAL);
    m_in.m_rs_pm_exec_restart.endpt=a;
    CHECK(do_execrestart()==EPERM); /* ordinary process */
    CHECK(!memcmp(&original_service,&mproc[service],sizeof original_service));
    CHECK(stage(a,1)==EINVAL);
    CHECK(stage(a,0)==OK&&!mp->mp_reply.m_pm_lexec_exec_new.suid);
    CHECK(stage(a,0)==EINVAL);
    CHECK(!strcmp(mproc[a].mp_name,"original")&&mproc[a].mp_svuid==7&&mproc[a].mp_svgid==8&&
        mproc[a].mp_frame_addr==1234&&mproc[a].mp_frame_len==32&&(mproc[a].mp_flags&TAINTED)&&!(mproc[a].mp_flags&PARTIAL_EXEC));
    CHECK(submit(b,2000)==SUSPEND && count==1);
    unsigned before=metadata_copies;
    CHECK(stage(b,0)==EPERM && metadata_copies==before);
    CHECK(submit(c,3000)==SUSPEND && count==1);
    CHECK((mproc[a].mp_flags&VFS_CALL) && (mproc[b].mp_flags&VFS_CALL) &&
        (mproc[c].mp_flags&VFS_CALL));
    CHECK(pm_native_exit_defer(&mproc[d]));
    CHECK(pm_native_exit_defer(&mproc[e]));
    CHECK((mproc[d].mp_flags&NATIVE_EXIT_PENDING) &&
        (mproc[e].mp_flags&NATIVE_EXIT_PENDING) && !exit_count);
    pm_native_exec_complete(&mproc[c]);
    CHECK(count==1 && !exit_count);
    mproc[a].mp_flags&=~VFS_CALL;
    pm_native_exec_result(&mproc[a],EIO);
    CHECK(!strcmp(mproc[a].mp_name,"original")&&mproc[a].mp_svuid==7&&mproc[a].mp_svgid==8&&
        mproc[a].mp_frame_addr==1234&&mproc[a].mp_frame_len==32&&(mproc[a].mp_flags&TAINTED)&&!(mproc[a].mp_flags&PARTIAL_EXEC));
    pm_native_exec_complete(&mproc[a]);
    CHECK(exit_count==2 && exited[0]==(endpoint_t)d &&
        exited[1]==(endpoint_t)e && exit_sent_count[0]==1 &&
        exit_sent_count[1]==1 && !(mproc[d].mp_flags&NATIVE_EXIT_PENDING) &&
        !(mproc[e].mp_flags&NATIVE_EXIT_PENDING) &&
        (mproc[d].mp_flags&TOLD_PARENT) && (mproc[e].mp_flags&ZOMBIE));
    CHECK(count==2 && sent[1].VFS_PM_ENDPT==(endpoint_t)b &&
        (vir_bytes)sent[1].VFS_PM_PATH==2000 &&
        (vir_bytes)sent[1].VFS_PM_FRAME==2032 &&
        sent[1].VFS_PM_FRAME_LEN==64 &&
        (vir_bytes)sent[1].VFS_PM_PS_STR==2096);
    mproc[b].mp_effuid=21;mproc[b].mp_effgid=22;
    CHECK(stage(b,0)==OK);
    mproc[b].mp_flags&=~VFS_CALL;
    pm_native_exec_result(&mproc[b],OK);
    CHECK(!strcmp(mproc[b].mp_name,"next")&&mproc[b].mp_frame_addr==0x800000-64&&
       mproc[b].mp_frame_len==64&&mproc[b].mp_svuid==21&&mproc[b].mp_svgid==22&&(mproc[b].mp_flags&TAINTED));
    pm_native_exec_complete(&mproc[b]);
    CHECK(count==3 && sent[2].VFS_PM_ENDPT==(endpoint_t)c &&
        (vir_bytes)sent[2].VFS_PM_PATH==3000);
    mproc[c].mp_flags&=~VFS_CALL;
    pm_native_exec_complete(&mproc[c]);
    CHECK(exit_count==2 && !pm_native_exit_defer(&mproc[e]));
    CHECK(submit(a,4000)==SUSPEND && count==4 &&
        (vir_bytes)sent[3].VFS_PM_PATH==4000);
    /* The marked path is not a credential transition. Exercise actual
     * PM stage, abort and commit with nonzero equal identities. */
    mp=&mproc[a];
    mp->mp_realuid=mp->mp_effuid=mp->mp_svuid=12;
    mp->mp_realgid=mp->mp_effgid=mp->mp_svgid=13;
    mp->mp_tracer=NO_TRACER;mp->mp_flags&=~TAINTED;
    CHECK(stage_ids(a,1,0,13)==EINVAL);
    CHECK(stage_ids(a,1,12,0)==EINVAL);
    CHECK(stage_ids(a,2,12,13)==EINVAL);
    mp->mp_tracer=1;CHECK(stage_ids(a,1,12,13)==EINVAL);mp->mp_tracer=NO_TRACER;
    mp->mp_realuid=11;CHECK(stage_ids(a,1,12,13)==EINVAL);mp->mp_realuid=12;
    mp->mp_realgid=11;CHECK(stage_ids(a,1,12,13)==EINVAL);mp->mp_realgid=13;
    mp->mp_svuid=11;CHECK(stage_ids(a,1,12,13)==EINVAL);mp->mp_svuid=12;
    mp->mp_svgid=11;CHECK(stage_ids(a,1,12,13)==EINVAL);mp->mp_svgid=13;
    CHECK(stage_ids(a,1,12,13)==OK && !mp->mp_reply.m_pm_lexec_exec_new.suid);
    CHECK(!(mp->mp_flags&TAINTED) && !strcmp(mp->mp_name,"original"));
    mp->mp_flags&=~VFS_CALL;pm_native_exec_result(mp,EIO);
    CHECK(!(mp->mp_flags&TAINTED) && !strcmp(mp->mp_name,"original") &&
        mp->mp_realuid==12 && mp->mp_effuid==12 && mp->mp_svuid==12 &&
        mp->mp_realgid==13 && mp->mp_effgid==13 && mp->mp_svgid==13);
    pm_native_exec_complete(mp);
    CHECK(submit(a,5000)==SUSPEND && count==5);
    CHECK(stage_ids(a,1,12,13)==OK && !mp->mp_reply.m_pm_lexec_exec_new.suid);
    CHECK(!(mp->mp_flags&TAINTED));
    mp->mp_flags&=~VFS_CALL;pm_native_exec_result(mp,OK);
    CHECK((mp->mp_flags&TAINTED) && !strcmp(mp->mp_name,"next") &&
        mp->mp_realuid==12 && mp->mp_effuid==12 && mp->mp_svuid==12 &&
        mp->mp_realgid==13 && mp->mp_effgid==13 && mp->mp_svgid==13);
    pm_native_exec_complete(mp);
    return 0;
}
