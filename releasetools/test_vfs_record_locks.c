/* Exercise actual shared VFS lock_op and lock_revive in an inert host
 * fixture. The file, process slots and copy boundaries are local data. */
#include "fs.h"
#include "file.h"
#include "lock.h"
#include "vnode.h"
#include <stdio.h>

struct fproc fproc[NR_PROCS], *fp;
struct worker_thread *self;
message m_in;
int nr_locks;
struct file_lock file_lock[NR_LOCKS];
static struct vnode node;
static struct filp file;
static struct flock arg;
static int revived, suspended, deny_copy;

#define CHECK(x) do { if (!(x)) { printf("VFS lock:%d: %s\n",__LINE__,#x); return 1; } } while (0)
void __assert13(const char *filep,int line,const char *fn,const char *expr)
{ (void)filep; (void)line; (void)fn; (void)expr; __builtin_trap(); }
void panic(const char *fmt,...) { (void)fmt; __builtin_trap(); }

int sys_datacopy_wrapper(endpoint_t src,vir_bytes sva,endpoint_t dst,vir_bytes dva,size_t n)
{
    if (deny_copy) return EFAULT;
    if (n!=sizeof(arg) || !((src==who_e && dst==VFS_PROC_NR && sva==(vir_bytes)&arg) ||
        (src==VFS_PROC_NR && dst==who_e && dva==(vir_bytes)&arg))) __builtin_trap();
    memcpy((void *)dva,(void *)sva,n);
    return OK;
}
void suspend(int why)
{
    if (why!=FP_BLOCKED_ON_FLOCK) __builtin_trap();
    fp->fp_blocked_on=why; suspended++;
}
void revive(endpoint_t ep,int result)
{
    if (result || ep!=fproc[1].fp_endpoint) __builtin_trap();
    fproc[1].fp_blocked_on=0; revived++;
}

static void select_proc(int i)
{
    fp=&fproc[i]; m_in.m_source=fp->fp_endpoint;
}
static int request(int cmd,int type,int whence,off_t start,off_t length)
{
    memset(&arg,0,sizeof(arg)); arg.l_type=type; arg.l_whence=whence;
    arg.l_start=start; arg.l_len=length;
    return lock_op(0,cmd,(vir_bytes)&arg);
}
int main(void)
{
    node.v_mode=S_IFREG; node.v_size=80; file.filp_mode=R_BIT|W_BIT; file.filp_vno=&node;
    for (int i=0;i<NR_PROCS;i++) fproc[i].fp_pid=PID_FREE;
    for (int i=0;i<2;i++) {
        fproc[i].fp_pid=10+i; fproc[i].fp_endpoint=0x100+i; fproc[i].fp_filp[0]=&file;
    }
    select_proc(0);
    CHECK(request(F_SETLK,F_WRLCK,SEEK_SET,0,0)==OK && nr_locks==1);
    select_proc(1);
    CHECK(request(F_GETLK,F_WRLCK,SEEK_SET,0,0)==OK && arg.l_type==F_WRLCK && arg.l_pid==10);
    CHECK(request(F_SETLK,F_UNLCK,SEEK_SET,0,0)==OK && nr_locks==1 && file_lock[0].lock_pid==10);
    CHECK(request(F_SETLK,F_WRLCK,SEEK_SET,0,0)==EAGAIN);
    CHECK(request(F_SETLKW,F_WRLCK,SEEK_SET,0,0)==SUSPEND && suspended==1 && revived==0);
    select_proc(0);
    CHECK(request(F_SETLK,F_UNLCK,SEEK_SET,0,0)==OK && nr_locks==0 && revived==1);
    select_proc(1);
    CHECK(request(F_SETLK,F_WRLCK,SEEK_SET,0,0)==OK && nr_locks==1);
    CHECK(request(F_SETLK,F_UNLCK,SEEK_SET,10,10)==OK && nr_locks==2);
    select_proc(0);
    CHECK(request(F_GETLK,F_WRLCK,SEEK_SET,10,10)==OK && arg.l_type==F_UNLCK);
    CHECK(request(F_GETLK,F_WRLCK,SEEK_SET,20,1)==OK && arg.l_type==F_WRLCK);
    CHECK(request(F_SETLK,F_UNLCK,SEEK_SET,0,0)==OK && nr_locks==2);
    select_proc(1);
    CHECK(request(F_SETLK,F_UNLCK,SEEK_SET,0,0)==OK && nr_locks==0);

    /* No signed-overflowing intermediate and no negative file range. */
    file.filp_pos=INT64_MAX;
    CHECK(request(F_SETLK,F_WRLCK,SEEK_CUR,1,1)==EINVAL);
    CHECK(request(F_SETLK,F_WRLCK,SEEK_CUR,0,2)==EINVAL);
    CHECK(request(F_SETLK,F_WRLCK,SEEK_SET,-1,1)==EINVAL);
    CHECK(request(F_SETLK,F_WRLCK,SEEK_END,-81,1)==EINVAL);
    CHECK(request(F_SETLK,F_WRLCK,SEEK_SET,0,-1)==EINVAL);
    CHECK(nr_locks==0);
    CHECK(request(F_SETLK,F_WRLCK,SEEK_CUR,0,1)==OK && nr_locks==1);
    select_proc(0);
    CHECK(request(F_GETLK,F_WRLCK,SEEK_SET,INT64_MAX,1)==OK && arg.l_len==1);
    select_proc(1);
    CHECK(request(F_SETLK,F_UNLCK,SEEK_SET,INT64_MAX,1)==OK && nr_locks==0);
    CHECK(request(F_SETLK,F_WRLCK,SEEK_SET,1,INT64_MAX)==OK);
    select_proc(0);
    CHECK(request(F_GETLK,F_WRLCK,SEEK_SET,1,1)==OK && arg.l_len==INT64_MAX);
    select_proc(1);
    CHECK(request(F_SETLK,F_UNLCK,SEEK_SET,1,INT64_MAX)==OK && nr_locks==0);

    /* A split that cannot fit must leave the entire table intact. */
    for (int i=0;i<NR_LOCKS;i++)
        CHECK(request(F_SETLK,F_WRLCK,SEEK_SET,i*100,10)==OK);
    struct file_lock snapshot[NR_LOCKS]; memcpy(snapshot,file_lock,sizeof(snapshot));
    CHECK(request(F_SETLK,F_UNLCK,SEEK_SET,3,1)==ENOLCK && nr_locks==NR_LOCKS);
    CHECK(!memcmp(snapshot,file_lock,sizeof(snapshot)));
    deny_copy=1;
    CHECK(request(F_SETLK,F_UNLCK,SEEK_SET,0,0)==EINVAL && !memcmp(snapshot,file_lock,sizeof(snapshot)));
    deny_copy=0;
    CHECK(request(F_SETLK,F_UNLCK,SEEK_SET,0,0)==OK && nr_locks==0);
    puts("PASS: actual shared VFS lock ownership, blocking, split rollback and 64-bit bounds");
    return 0;
}
