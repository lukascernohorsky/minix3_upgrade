/* This file handles the EXEC system call.  It performs the work as follows:
 *    - see if the permissions allow the file to be executed
 *    - read the header and extract the sizes
 *    - fetch the initial args and environment from the user space
 *    - allocate the memory for the new process
 *    - copy the initial stack from PM to the process
 *    - read in the text and data segments and copy to the process
 *    - take care of setuid and setgid bits
 *    - fix up 'mproc' table
 *    - tell kernel about EXEC
 *    - save offset to initial argc (for procfs)
 *
 * The entry points into this file are:
 *   do_exec:	 perform the EXEC system call
 *   do_newexec: handle PM part of exec call after VFS
 *   do_execrestart: finish the special exec call for RS
 *   exec_restart: finish a regular exec call
 */

#include "pm.h"
#include <sys/stat.h>
#include <minix/callnr.h>
#include <minix/endpoint.h>
#include <minix/com.h>
#include <minix/vm.h>
#include <minix/boot_proc_count.h>
#include <signal.h>
#include <libexec.h>
#include <sys/ptrace.h>
#include "mproc.h"

#define ESCRIPT	(-2000)	/* Returned by read_header for a #! script. */
#define PTRSIZE	sizeof(char *) /* Size of pointers in argv[] and envp[]. */

#if defined(__x86_64__) && defined(__LP64__)
/* The native VM currently stages and commits one image at a time.
 * Queue ordinary exec requests in PM rather than interleave the
 * VFS/VM/PM transaction. VFS_CALL on a queued process retains normal
 * signal deferral; it is cleared only immediately before forwarding. */
#define PM_NATIVE_EXEC_QUEUE_CAPACITY NR_PROCS
#include "native_exec_queue.h"
static struct pm_native_exec_queue native_exec_queue;
static struct pm_native_exec_queue native_exit_queue;
static message native_exec_waiting[NR_PROCS];
static endpoint_t native_exec_active=NONE;

/* Native static user exec has a separate unpublished VM image. Unlike
 * the legacy destructive exec path, neither the process credentials
 * nor the name/frame metadata need to change until VFS confirms commit.
 * Only the serialized, exact ordinary VFS transaction may stage this. */
static struct {
    endpoint_t endpoint;
    vir_bytes frame_addr,frame_len;
    char name[PROC_NAME_LEN];
    uid_t effective_uid;
    gid_t effective_gid;
    int same_id_marked,valid;
} native_exec_meta;

static int native_exec_identity_unchanged(const struct mproc *rmp,
    const struct exec_info *args)
{
    if (!args->allow_setuid) return 1;
    return args->allow_setuid==1 && rmp->mp_tracer==NO_TRACER &&
        args->new_uid==rmp->mp_effuid && args->new_gid==rmp->mp_effgid &&
        rmp->mp_realuid==rmp->mp_effuid && rmp->mp_svuid==rmp->mp_effuid &&
        rmp->mp_realgid==rmp->mp_effgid && rmp->mp_svgid==rmp->mp_effgid;
}

static int native_exec_stage_metadata(struct mproc *rmp,const struct exec_info *args)
{
    if (!rmp || native_exec_active!=rmp->mp_endpoint ||
        args->proc_e!=rmp->mp_endpoint || native_exec_meta.valid ||
        (rmp->mp_flags&(IN_USE|VFS_CALL|PRIV_PROC|PARTIAL_EXEC|EXITING))!=(IN_USE|VFS_CALL) ||
        !native_exec_identity_unchanged(rmp,args) || !args->frame_len ||
        args->frame_len>MINIX_NATIVE_EXEC_STACK_MAX || args->stack_high<args->frame_len)
        return EINVAL;
    native_exec_meta.endpoint=rmp->mp_endpoint;
    native_exec_meta.frame_addr=args->stack_high-args->frame_len;
    native_exec_meta.frame_len=args->frame_len;
    memcpy(native_exec_meta.name,args->progname,sizeof(native_exec_meta.name));
    native_exec_meta.name[PROC_NAME_LEN-1]='\0';
    native_exec_meta.effective_uid=rmp->mp_effuid;
    native_exec_meta.effective_gid=rmp->mp_effgid;
    native_exec_meta.same_id_marked=args->allow_setuid==1;
    native_exec_meta.valid=1;
    return OK;
}

/* Called exclusively for the normal VFS exec reply. The native VFS path
 * sends failure only before publication (after a successful abort if
 * staged); a failed abort is fatal rather than resuming ambiguous state. */
void pm_native_exec_result(struct mproc *rmp,int result)
{
    if (native_exec_active!=rmp->mp_endpoint) return;
    if (native_exec_meta.valid && native_exec_meta.endpoint!=rmp->mp_endpoint)
        panic("native exec metadata identity");
    if (result==OK) {
        if (!native_exec_meta.valid)
            panic("native exec success without staged metadata");
        /* No effective credential changes; even a same-ID marked file
         * must be tainted, and only after the actual commit succeeds. */
        if (native_exec_meta.effective_uid!=rmp->mp_effuid ||
            native_exec_meta.effective_gid!=rmp->mp_effgid ||
            (native_exec_meta.same_id_marked &&
                (rmp->mp_tracer!=NO_TRACER || rmp->mp_realuid!=rmp->mp_effuid ||
                 rmp->mp_svuid!=rmp->mp_effuid || rmp->mp_realgid!=rmp->mp_effgid ||
                 rmp->mp_svgid!=rmp->mp_effgid)))
            panic("native exec identity changed during commit");
        rmp->mp_svuid=rmp->mp_effuid;
        rmp->mp_svgid=rmp->mp_effgid;
        rmp->mp_flags&=~TAINTED;
        if (native_exec_meta.same_id_marked || rmp->mp_effuid!=rmp->mp_realuid ||
            rmp->mp_effgid!=rmp->mp_realgid)
            rmp->mp_flags|=TAINTED;
        memcpy(rmp->mp_name,native_exec_meta.name,sizeof(rmp->mp_name));
        rmp->mp_frame_addr=native_exec_meta.frame_addr;
        rmp->mp_frame_len=native_exec_meta.frame_len;
    }
    memset(&native_exec_meta,0,sizeof(native_exec_meta));
}

static int native_exec_submit(struct mproc *rmp, message *m)
{
    if (native_exec_active==NONE) {
        native_exec_active=rmp->mp_endpoint;
        tell_vfs(rmp,m);
        return SUSPEND;
    }
    const int slot=(int)(rmp-mproc);
    if (slot<NR_BOOT_MODULES || slot>=NR_PROCS ||
        (rmp->mp_flags&(VFS_CALL|EVENT_CALL)) ||
        !pm_native_exec_enqueue(&native_exec_queue,rmp->mp_endpoint))
        return EBUSY;
    native_exec_waiting[slot]=*m;
    rmp->mp_flags|=VFS_CALL;
    return SUSPEND;
}

/* The kernel's ordinary cleanup of a stopped process must not overlap
 * an unfinished native image transaction. Defer only the final exit
 * step, after VFS and event subscribers have already completed.
 * Keep the PM slot reserved even if the parent has collected status. */
int pm_native_exit_defer(struct mproc *rmp)
{
    if (native_exec_active==NONE || (rmp->mp_flags&PRIV_PROC))
        return 0;
    const int slot=(int)(rmp-mproc);
    const unsigned required=IN_USE|EXITING|PROC_STOPPED;
    if (slot<NR_BOOT_MODULES || slot>=NR_PROCS ||
        rmp->mp_endpoint==native_exec_active ||
        (rmp->mp_flags&required)!=required ||
        (rmp->mp_flags&(VFS_CALL|EVENT_CALL|NATIVE_EXIT_PENDING)) ||
        !pm_native_exec_enqueue(&native_exit_queue,rmp->mp_endpoint))
        panic("native exit queue invariant");
    rmp->mp_flags|=NATIVE_EXIT_PENDING;
    return 1;
}

static void native_exit_drain(void)
{
    int32_t next;
    while (pm_native_exec_dequeue(&native_exit_queue,&next)) {
        int slot;
        const unsigned required=IN_USE|EXITING|PROC_STOPPED|NATIVE_EXIT_PENDING;
        if (pm_isokendpt(next,&slot)!=OK ||
            slot<NR_BOOT_MODULES || slot>=NR_PROCS ||
            mproc[slot].mp_endpoint!=next ||
            (mproc[slot].mp_flags&required)!=required ||
            (mproc[slot].mp_flags&(VFS_CALL|EVENT_CALL|PRIV_PROC)))
            panic("native exit queue drain invariant");
        mproc[slot].mp_flags&=~NATIVE_EXIT_PENDING;
        exit_restart(&mproc[slot]);
    }
}

void pm_native_exec_complete(struct mproc *rmp)
{
    if (native_exec_active!=rmp->mp_endpoint) return;
    if (native_exec_meta.valid) panic("native exec metadata not finalized");
    native_exec_active=NONE;
    /* Finalize completed exits before starting another native exec.
     * The kernel's existing transaction and ownership guards remain
     * authoritative; do not retry failed sys_clear or vm_exit here. */
    native_exit_drain();
    int32_t next;
    while (pm_native_exec_dequeue(&native_exec_queue,&next)) {
        int slot;
        if (pm_isokendpt(next,&slot)!=OK) continue;
        if (slot<NR_BOOT_MODULES || slot>=NR_PROCS ||
            mproc[slot].mp_endpoint!=next ||
            native_exec_waiting[slot].VFS_PM_ENDPT!=next ||
            native_exec_waiting[slot].m_type!=VFS_PM_EXEC ||
            !(mproc[slot].mp_flags&VFS_CALL) ||
            (mproc[slot].mp_flags&(EVENT_CALL|EXITING)))
            panic("native exec queue invariant");
        message m=native_exec_waiting[slot];
        memset(&native_exec_waiting[slot],0,sizeof(m));
        mproc[slot].mp_flags&=~VFS_CALL;
        native_exec_active=next;
        tell_vfs(&mproc[slot],&m);
        break;
    }
}
#endif

/*===========================================================================*
 *				do_exec					     *
 *===========================================================================*/
int
do_exec(void)
{
	message m;

	/* Forward call to VFS */
	memset(&m, 0, sizeof(m));
	m.m_type = VFS_PM_EXEC;
	m.VFS_PM_ENDPT = mp->mp_endpoint;
	m.VFS_PM_PATH = (void *)m_in.m_lc_pm_exec.name;
	m.VFS_PM_PATH_LEN = m_in.m_lc_pm_exec.namelen;
	m.VFS_PM_FRAME = (void *)m_in.m_lc_pm_exec.frame;
	m.VFS_PM_FRAME_LEN = m_in.m_lc_pm_exec.framelen;
	m.VFS_PM_PS_STR = m_in.m_lc_pm_exec.ps_str;

#if defined(__x86_64__) && defined(__LP64__)
	if (_ENDPOINT_P(mp->mp_endpoint)>=NR_BOOT_MODULES)
		return native_exec_submit(mp,&m);
#endif
	tell_vfs(mp, &m);

	/* Do not reply */
	return SUSPEND;
}


/*===========================================================================*
 *				do_newexec				     *
 *===========================================================================*/
int do_newexec(void)
{
	int proc_e, proc_n, allow_setuid;
	vir_bytes ptr;
	struct mproc *rmp;
	struct exec_info args;
	int r;

	if (who_e != VFS_PROC_NR && who_e != RS_PROC_NR)
		return EPERM;

	proc_e= m_in.m_lexec_pm_exec_new.endpt;
	r= pm_isokendpt(proc_e, &proc_n);
	if (r != OK) {
#if defined(__x86_64__) && defined(__LP64__)
		return r;
#else
		panic("do_newexec: got bad endpoint: %d", proc_e);
#endif
	}
	rmp= &mproc[proc_n];
#if defined(__x86_64__) && defined(__LP64__)
	/* Validate the owner before asking the kernel to copy metadata. A
	 * delayed or unrelated newexec has no native copy authorization.
	 * Return the error instead of turning a rejected copy into a PM panic. */
	if (who_e==VFS_PROC_NR && proc_n>=NR_BOOT_MODULES) {
		if (native_exec_active!=rmp->mp_endpoint) return EPERM;
	} else if (who_e==RS_PROC_NR) {
		/* RS must not use newexec on boot services, ordinary users or
		 * an exiting/replaced child. This is not a service-admission gate. */
		if (proc_n<NR_BOOT_MODULES || rmp->mp_parent!=RS_PROC_NR ||
		    (rmp->mp_flags&(IN_USE|PRIV_PROC|EXITING|PARTIAL_EXEC))!=(IN_USE|PRIV_PROC))
			return EPERM;
	}
#endif
	ptr= m_in.m_lexec_pm_exec_new.ptr;
	r= sys_datacopy(who_e, ptr, SELF, (vir_bytes)&args, sizeof(args));
	if (r != OK) {
#if defined(__x86_64__) && defined(__LP64__)
		return r;
#else
		panic("do_newexec: sys_datacopy failed: %d", r);
#endif
	}

#if defined(__x86_64__) && defined(__LP64__)
	if (who_e==RS_PROC_NR && (args.proc_e!=rmp->mp_endpoint ||
	    args.allow_setuid || !args.frame_len || args.frame_len>ARG_MAX ||
	    args.stack_high<args.frame_len)) return EINVAL;
	if (who_e==VFS_PROC_NR && proc_n>=NR_BOOT_MODULES) {
		r=native_exec_stage_metadata(rmp,&args);
		/* Never request a VFS credential update on native exec. */
		mp->mp_reply.m_pm_lexec_exec_new.suid=0;
		return r;
	}
#endif

	allow_setuid = 0;	/* Do not allow setuid execution */
	rmp->mp_flags &= ~TAINTED;	/* By default not tainted */

	if (rmp->mp_tracer == NO_TRACER) {
		/* Okay, setuid execution is allowed */
		allow_setuid = 1;
	}

	if (allow_setuid && args.allow_setuid) {
		rmp->mp_effuid = args.new_uid;
		rmp->mp_effgid = args.new_gid;
	}

	/* Always update the saved user and group ID at this point. */
	rmp->mp_svuid = rmp->mp_effuid;
	rmp->mp_svgid = rmp->mp_effgid;

	/* A process is considered 'tainted' when it's executing with
	 * setuid or setgid bit set, or when the real{u,g}id doesn't
	 * match the eff{u,g}id, respectively. */
	if (allow_setuid && args.allow_setuid) {
		/* Program has setuid and/or setgid bits set */
		rmp->mp_flags |= TAINTED;
	} else if (rmp->mp_effuid != rmp->mp_realuid ||
		   rmp->mp_effgid != rmp->mp_realgid) {
		rmp->mp_flags |= TAINTED;
	}

	/* System will save command line for debugging, ps(1) output, etc. */
	strncpy(rmp->mp_name, args.progname, PROC_NAME_LEN-1);
	rmp->mp_name[PROC_NAME_LEN-1] = '\0';

	/* Save offset to initial argc (for procfs) */
	rmp->mp_frame_addr = (vir_bytes) args.stack_high - args.frame_len;
	rmp->mp_frame_len = args.frame_len;

	/* Kill process if something goes wrong after this point. */
	rmp->mp_flags |= PARTIAL_EXEC;

	mp->mp_reply.m_pm_lexec_exec_new.suid = (allow_setuid && args.allow_setuid);

	return r;
}

/*===========================================================================*
 *				do_execrestart				     *
 *===========================================================================*/
int do_execrestart(void)
{
	int proc_e, proc_n, result;
	struct mproc *rmp;
	vir_bytes pc, ps_str;

	if (who_e != RS_PROC_NR)
		return EPERM;

	proc_e = m_in.m_rs_pm_exec_restart.endpt;
	int r=pm_isokendpt(proc_e, &proc_n);
	if (r != OK) {
#if defined(__x86_64__) && defined(__LP64__)
		return r;
#else
		panic("do_execrestart: got bad endpoint: %d", proc_e);
#endif
	}
	rmp = &mproc[proc_n];
#if defined(__x86_64__) && defined(__LP64__)
	/* No restart before this exact RS child has accepted newexec.
	 * In particular, a rejected or stale newexec cannot trigger the
	 * destructive legacy completion path on a different process. */
	if (proc_n<NR_BOOT_MODULES || rmp->mp_parent!=RS_PROC_NR ||
	    (rmp->mp_flags&(IN_USE|PRIV_PROC|PARTIAL_EXEC|EXITING))!=(IN_USE|PRIV_PROC|PARTIAL_EXEC))
		return EPERM;
#endif
	result = m_in.m_rs_pm_exec_restart.result;
	pc = m_in.m_rs_pm_exec_restart.pc;
	ps_str = m_in.m_rs_pm_exec_restart.ps_str;

	exec_restart(rmp, result, pc, rmp->mp_frame_addr, ps_str);

	return OK;
}

/*===========================================================================*
 *				exec_restart				     *
 *===========================================================================*/
void exec_restart(struct mproc *rmp, int result, vir_bytes pc, vir_bytes sp,
       vir_bytes ps_str)
{
	int r, sn;

	if (result != OK)
	{
		if (rmp->mp_flags & PARTIAL_EXEC)
		{
			/* Use SIGKILL to signal that something went wrong */
			sys_kill(rmp->mp_endpoint, SIGKILL);
			return;
		}
		reply(rmp-mproc, result);
		return;
	}

	rmp->mp_flags &= ~PARTIAL_EXEC;

	/* Fix 'mproc' fields, tell kernel that exec is done, reset caught
	 * sigs.
	 */
	for (sn = 1; sn < _NSIG; sn++) {
		if (sigismember(&rmp->mp_catch, sn)) {
			sigdelset(&rmp->mp_catch, sn);
			rmp->mp_sigact[sn].sa_handler = SIG_DFL;
			sigemptyset(&rmp->mp_sigact[sn].sa_mask);
		}
	}

	/* Cause a signal if this process is traced.
	 * Do this before making the process runnable again!
	 */
	if (rmp->mp_tracer != NO_TRACER && !(rmp->mp_trace_flags & TO_NOEXEC))
	{
		sn = (rmp->mp_trace_flags & TO_ALTEXEC) ? SIGSTOP : SIGTRAP;

		check_sig(rmp->mp_pid, sn, FALSE /* ksig */);
	}

	/* Call kernel to exec with SP and PC set by VFS. */
	r = sys_exec(rmp->mp_endpoint, sp, (vir_bytes)rmp->mp_name, pc, ps_str);
	if (r != OK) panic("sys_exec failed: %d", r);
}

