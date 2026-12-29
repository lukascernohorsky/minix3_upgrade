/* Host model of the actual PM do_exec queue, using an inert VFS transport.
 * No native service or kernel access is made by this fixture. */
#include "pm.h"
#include "mproc.h"
#include <minix/boot_proc_count.h>
#include <minix/endpoint.h>
#include <string.h>
#define CHECK(e) do { if (!(e)) return __LINE__; } while (0)
struct mproc mproc[NR_PROCS];
struct mproc *mp;
message m_in;
static message sent[4];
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
    if (count>=4 || rmp->mp_flags&(VFS_CALL|EVENT_CALL)) __builtin_trap();
    sent[count++]=*m;
    rmp->mp_flags|=VFS_CALL;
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
    CHECK(submit(b,2000)==SUSPEND && count==1);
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
    mproc[b].mp_flags&=~VFS_CALL;
    pm_native_exec_complete(&mproc[b]);
    CHECK(count==3 && sent[2].VFS_PM_ENDPT==(endpoint_t)c &&
        (vir_bytes)sent[2].VFS_PM_PATH==3000);
    mproc[c].mp_flags&=~VFS_CALL;
    pm_native_exec_complete(&mproc[c]);
    CHECK(exit_count==2 && !pm_native_exit_defer(&mproc[e]));
    CHECK(submit(a,4000)==SUSPEND && count==4 &&
        (vir_bytes)sent[3].VFS_PM_PATH==4000);
    return 0;
}
