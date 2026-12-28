/* Initial native MINIX signal and FPU context ABI. PM remains responsible
 * for Unix signal semantics; the kernel owns all register validation. */
#include "kernel/system.h"
#include "native_boot_vm.h"
#include "native_cpu_tables.h"
#include <signal.h>
#include <machine/mcontext.h>
#include <string.h>

#define USER_FLAGS_REQUIRED UINT64_C(0x202)
#define USER_FLAGS_ALLOWED UINT64_C(0x250fd7)
/* Explicit pad ensures entry RSP % 16 == 8 and trampoline RSP % 16 == 0. */
struct native_sigframe {
    uint64_t pad, ret;
    struct sigcontext sc;
};
_Static_assert(offsetof(struct native_sigframe,sc)==16,"signal trampoline");
_Static_assert(sizeof(struct sigcontext)==720,"native signal context ABI");
_Static_assert(sizeof(mcontext_t)==728,"native mcontext ABI");

static struct proc *
pm_target(struct proc *caller, endpoint_t ep, int sending)
{
    int nr;
    if (caller!=proc_addr(PM_PROC_NR) || !isokendpt(ep,&nr) || nr<0)
        return NULL;
    struct proc *p=proc_addr(nr);
    if (!amd64_boot_copy_ready(p) || p==caller || !p->p_seg.fpu_state)
        return NULL;
    if (sending ? !RTS_ISSET(p,RTS_PROC_STOP) :
        (RTS_ISSET(p,RTS_SENDING) || !RTS_ISSET(p,RTS_RECEIVING) ||
         !(p->p_misc_flags&MF_REPLY_PEND) || p->p_getfrom_e!=caller->p_endpoint))
        return NULL;
    return p;
}

static int
valid_frame(const struct sigcontext *sc)
{
    const struct stackframe_s *f=&sc->sc_reg;
    return sc->sc_magic==SC_MAGIC && !(sc->sc_flags&~(uint64_t)SC_AMD64_FPU) &&
        f->cs==AMD64_NATIVE_UCODE && f->ss==AMD64_NATIVE_UDATA &&
        (f->psw&USER_FLAGS_REQUIRED)==USER_FLAGS_REQUIRED &&
        !(f->psw&~USER_FLAGS_ALLOWED) &&
        f->pc && f->pc<kinfo.user_end && f->sp && f->sp<kinfo.user_end &&
        sc->sc_fs_base<kinfo.user_end && sc->sc_gs_base<kinfo.user_end &&
        (!(sc->sc_flags&SC_AMD64_FPU) || amd64_native_fpu_valid(&sc->sc_fpu_state));
}

int
do_sigsend(struct proc *caller, message *m)
{
    struct proc *p=pm_target(caller,m->m_sigcalls.endpt,1);
    struct sigmsg sig;
    struct native_sigframe fr;
    if (!p) return EPERM;
    int r=amd64_boot_context_copy(caller,caller,(vir_bytes)m->m_sigcalls.sigctx,
        &sig,sizeof(sig),0);
    if (r!=OK) return r;
    if (sig.sm_signo<1 || sig.sm_signo>=_NSIG ||
        sig.sm_signo==SIGKILL || sig.sm_signo==SIGSTOP) return EINVAL;
    if (amd64_boot_context_mapping(p,sig.sm_sighandler,0)!=OK ||
        amd64_boot_context_mapping(p,sig.sm_sigreturn,0)!=OK ||
        p->p_reg.sp<128+sizeof(fr)+16) return EFAULT;

    vir_bytes base=(p->p_reg.sp-128-sizeof(fr))&~UINT64_C(15);
    memset(&fr,0,sizeof(fr));
    fr.ret=sig.sm_sigreturn;
    fr.sc.sc_mask=sig.sm_mask;
    fr.sc.sc_magic=SC_MAGIC;
    fr.sc.sc_reg=p->p_reg;
    fr.sc.sc_fs_base=p->p_seg.fs_base;
    fr.sc.sc_gs_base=p->p_seg.gs_base;
    if (proc_used_fpu(p)) {
        save_fpu(p);
        fr.sc.sc_flags=SC_AMD64_FPU;
        fr.sc.sc_fpu_state=*p->p_seg.fpu_state;
    }
    if (!valid_frame(&fr.sc)) return EINVAL;
    r=amd64_boot_context_copy(caller,p,base,&fr,sizeof(fr),1);
    if (r!=OK) return r;

    /* Commit only after the entire frame was copied successfully. */
    p->p_reg.pc=sig.sm_sighandler;
    p->p_reg.sp=base+offsetof(struct native_sigframe,ret);
    p->p_reg.di=sig.sm_signo;
    p->p_reg.si=0;
    p->p_reg.dx=base+offsetof(struct native_sigframe,sc);
    p->p_reg.retreg=0;
    p->p_reg.psw&=~UINT64_C(0x10500); /* TF, DF, RF */
    p->p_misc_flags&=~MF_FPU_INITIALIZED;
    p->p_misc_flags|=MF_CONTEXT_SET;
    return OK;
}

int
do_sigreturn(struct proc *caller, message *m)
{
    struct proc *p=pm_target(caller,m->m_sigcalls.endpt,0);
    struct sigcontext sc;
    if (!p) return EPERM;
    int r=amd64_boot_context_copy(caller,p,(vir_bytes)m->m_sigcalls.sigctx,&sc,sizeof(sc),0);
    if (r!=OK) return r;
    if (!valid_frame(&sc)) return EINVAL;
    if (amd64_boot_context_mapping(p,sc.sc_reg.pc,0)!=OK ||
        amd64_boot_context_mapping(p,sc.sc_reg.sp,1)!=OK) return EFAULT;
    p->p_reg=sc.sc_reg;
    p->p_seg.fs_base=sc.sc_fs_base;
    p->p_seg.gs_base=sc.sc_gs_base;
    if (sc.sc_flags&SC_AMD64_FPU) {
        *p->p_seg.fpu_state=sc.sc_fpu_state;
        p->p_misc_flags|=MF_FPU_INITIALIZED;
    } else p->p_misc_flags&=~MF_FPU_INITIALIZED;
    release_fpu(p);
    p->p_misc_flags|=MF_CONTEXT_SET;
    return OK;
}

/* As in the original MINIX get/setmcontext calls, the userland context
 * routines own the integer registers; PM requests only FPU state here.
 * Native eager entry has saved the suspended caller's x87/SSE image. */
int
do_getmcontext(struct proc *caller, message *m)
{
    struct proc *p=pm_target(caller,m->m_lsys_krn_sys_getmcontext.endpt,0);
    mcontext_t mc;
    if (!p || !proc_used_fpu(p)) return EINVAL;
    vir_bytes ptr=m->m_lsys_krn_sys_getmcontext.ctx_ptr;
    int r=amd64_boot_context_copy(caller,p,ptr,&mc,sizeof(mc),0);
    if (r!=OK) return r;
    save_fpu(p);
    memcpy(mc.__fpregs.__fxsave,p->p_seg.fpu_state,FPU_XFP_SIZE);
    return amd64_boot_context_copy(caller,p,ptr,&mc,sizeof(mc),1);
}

int
do_setmcontext(struct proc *caller, message *m)
{
    struct proc *p=pm_target(caller,m->m_lsys_krn_sys_setmcontext.endpt,0);
    mcontext_t mc;
    union fpu_state_u f;
    if (!p) return EPERM;
    int r=amd64_boot_context_copy(caller,p,m->m_lsys_krn_sys_setmcontext.ctx_ptr,
        &mc,sizeof(mc),0);
    if (r!=OK) return r;
    memcpy(&f,mc.__fpregs.__fxsave,sizeof(f));
    if (!amd64_native_fpu_valid(&f)) return EINVAL;
    *p->p_seg.fpu_state=f;
    p->p_misc_flags|=MF_FPU_INITIALIZED;
    release_fpu(p);
    return OK;
}
