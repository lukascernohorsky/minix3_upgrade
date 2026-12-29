/* Host model for actual common do_runctl. Only the local, inert process
 * table and ordinary blocked user state are used. No host process
 * receives a signal, stop, resume or other process-control operation. */
#include "kernel/system.h"
#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

struct proc proc[NR_TASKS+NR_PROCS];
enum { slot=NR_PROCS-1 };
static const endpoint_t user_endpoint=0x800e;
static unsigned enqueues,dequeues;

#if DEBUG_ENABLE_IPC_WARNINGS
int isokendpt_f(const char *file,int line,endpoint_t endpoint,int *number,int f)
{
    (void)file; (void)line;
#else
int isokendpt_f(endpoint_t endpoint,int *number,int f)
{
#endif
    (void)f;
    if (endpoint!=user_endpoint) return 0;
    *number=slot;
    return 1;
}

void enqueue(struct proc *p) { (void)p; enqueues++; }
void dequeue(struct proc *p) { (void)p; dequeues++; }

void
__assert13(const char *file,int line,const char *func,const char *expr)
{
    (void)file; (void)line; (void)func; (void)expr;
    abort();
}
static int
run(int action,int flags,endpoint_t endpoint)
{
    message m;
    memset(&m,0,sizeof(m));
    m.RC_ENDPT=endpoint; m.RC_ACTION=action; m.RC_FLAGS=flags;
    return do_runctl(proc_addr(PM_PROC_NR),&m);
}
int
main(void)
{
    struct proc *user=proc_addr(slot);
    user->p_nr=slot;
    user->p_endpoint=user_endpoint;
    user->p_getfrom_e=PM_PROC_NR;
    user->p_rts_flags=RTS_RECEIVING;

    if (run(RC_STOP,RC_DELAY,user_endpoint)!=OK ||
        !RTS_ISSET(user,RTS_PROC_STOP) ||
        run(RC_RESUME,0,user_endpoint)!=OK ||
        RTS_ISSET(user,RTS_PROC_STOP) || enqueues || dequeues) return 1;

    user->p_rts_flags=RTS_RECEIVING|RTS_SENDING;
    if (run(RC_STOP,RC_DELAY,user_endpoint)!=EBUSY ||
        RTS_ISSET(user,RTS_PROC_STOP) || !(user->p_misc_flags&MF_SIG_DELAY))
        return 2;

    user->p_rts_flags=RTS_RECEIVING;
    user->p_misc_flags=0;
    if (run(RC_STOP,0,user_endpoint+1)!=EINVAL ||
        RTS_ISSET(user,RTS_PROC_STOP)) return 3;
    if (run(RC_STOP,0,user_endpoint)!=OK || !RTS_ISSET(user,RTS_PROC_STOP))
        return 4;
    puts("PASS: actual common runctl blocked stop/resume and real delay status (host model)");
    return 0;
}
