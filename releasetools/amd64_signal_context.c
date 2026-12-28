/* Host ABI regression of actual native context handlers. Substitute only
 * mapped user memory and CPU FPU availability; no guest execution claimed. */
#include "kernel/system.h"
#include "native_boot_vm.h"
#include "native_cpu_tables.h"
#include <signal.h>
#include <machine/mcontext.h>
#include <string.h>

static struct proc *pm, *target;
static _Alignas(16) unsigned char stack[4096];
static struct sigmsg sig;
static int deny_write;
static const vir_bytes handler=0x400000, trampoline=0x401000, interrupted=0x402000;

void panic(const char *fmt, ...) { __builtin_trap(); }
void __assert13(const char *file, int line, const char *func, const char *expr)
{ __builtin_trap(); }
void save_fpu(struct proc *p) { if (p!=target || !proc_used_fpu(p)) __builtin_trap(); }
int amd64_native_fpu_valid(const union fpu_state_u *f)
{ return !(f->xfp_regs.fp_mxcsr&~0xffbfU); }
int amd64_boot_copy_ready(struct proc *p) { return p==pm || p==target; }

int amd64_boot_context_mapping(struct proc *p, vir_bytes va, int write)
{
    if (p!=target) return EFAULT;
    if (write) return va>=(vir_bytes)stack && va<(vir_bytes)(stack+sizeof(stack)) ? OK : EFAULT;
    return va==handler || va==trampoline || va==interrupted ? OK : EFAULT;
}
int amd64_boot_context_copy(struct proc *caller, struct proc *p,
    vir_bytes va, void *data, size_t n, int write)
{
    if (caller!=pm || (write && deny_write)) return EFAULT;
    if (p==pm && va==(vir_bytes)&sig && n==sizeof(sig) && !write) {
        memcpy(data,&sig,n);
        return OK;
    }
    vir_bytes base=(vir_bytes)stack, end=base+sizeof(stack);
    if (p!=target || va<base || va>end || n>end-va) return EFAULT;
    if (write) memcpy((void *)va,data,n);
    else memcpy(data,(void *)va,n);
    return OK;
}
int main(void)
{
    proc_init();
    kinfo.user_end=UINT64_C(0x800000000000);
    pm=proc_addr(PM_PROC_NR);
    target=proc_addr(INIT_PROC_NR);
    target->p_rts_flags=RTS_PROC_STOP;
    target->p_reg.pc=interrupted;
    target->p_reg.sp=(vir_bytes)(stack+sizeof(stack)-16);
    target->p_reg.r14=UINT64_C(0x1234567887654321);
    target->p_reg.retreg=17;
    target->p_seg.fs_base=0x12340000;
    target->p_misc_flags|=MF_FPU_INITIALIZED;
    target->p_seg.fpu_state->xfp_regs.fp_xmm_regs[15][0]=42;
    struct stackframe_s original=target->p_reg;
    memset(stack,0x55,sizeof(stack));
    sig.sm_signo=SIGTERM;
    sig.sm_sighandler=handler;
    sig.sm_sigreturn=trampoline;
    message m={0};
    m.m_sigcalls.endpt=target->p_endpoint;
    m.m_sigcalls.sigctx=&sig;
    if (do_sigsend(target,&m)!=EPERM) return 1;
    deny_write=1;
    if (do_sigsend(pm,&m)!=EFAULT || memcmp(&original,&target->p_reg,sizeof(original)))
        return 2;
    deny_write=0;
    if (do_sigsend(pm,&m)!=OK || target->p_reg.di!=SIGTERM ||
        target->p_reg.pc!=handler || target->p_reg.sp%16!=8 ||
        proc_used_fpu(target) || !(target->p_misc_flags&MF_CONTEXT_SET)) return 3;
    if (*(uint64_t *)target->p_reg.sp!=trampoline) return 4;
    struct sigcontext *sc=(void *)(target->p_reg.sp+8);
    if ((vir_bytes)sc!=target->p_reg.dx || (vir_bytes)sc%16 ||
        sc->sc_magic!=SC_MAGIC || sc->sc_flags!=SC_AMD64_FPU ||
        memcmp(&sc->sc_reg,&original,sizeof(original)) ||
        sc->sc_fs_base!=0x12340000 || sc->sc_fpu_state.xfp_regs.fp_xmm_regs[15][0]!=42)
        return 5;
    for (vir_bytes va=original.sp-128;va<original.sp;++va)
        if (*(unsigned char *)va!=0x55) return 6;
    m.m_sigcalls.sigctx=sc;
    target->p_rts_flags=RTS_RECEIVING;
    target->p_getfrom_e=pm->p_endpoint;
    target->p_misc_flags|=MF_REPLY_PEND;
    struct stackframe_s pending=target->p_reg;
    sc->sc_reg.cs=AMD64_NATIVE_KCODE;
    if (do_sigreturn(pm,&m)!=EINVAL || memcmp(&pending,&target->p_reg,sizeof(pending))) return 7;
    sc->sc_reg.cs=AMD64_NATIVE_UCODE;
    sc->sc_reg.psw|=0x3000;
    if (do_sigreturn(pm,&m)!=EINVAL) return 8;
    sc->sc_reg.psw=original.psw;
    sc->sc_flags|=UINT64_C(1)<<40;
    if (do_sigreturn(pm,&m)!=EINVAL) return 9;
    sc->sc_flags=SC_AMD64_FPU;
    sc->sc_fpu_state.xfp_regs.fp_mxcsr=0xffffffff;
    if (do_sigreturn(pm,&m)!=EINVAL) return 10;
    sc->sc_fpu_state.xfp_regs.fp_mxcsr=0x1f80;
    sc->sc_reg.pc=0xffff800000000000ULL;
    if (do_sigreturn(pm,&m)!=EINVAL) return 11;
    sc->sc_reg.pc=original.pc;
    if (do_sigreturn(pm,&m)!=OK || memcmp(&original,&target->p_reg,sizeof(original)) ||
        target->p_seg.fs_base!=0x12340000 || !proc_used_fpu(target) ||
        target->p_seg.fpu_state->xfp_regs.fp_xmm_regs[15][0]!=42) return 12;

    mcontext_t *mc=(void *)stack;
    memset(mc,0,sizeof(*mc));
    mc->__gregs[_REG_R15]=0x1234;
    message c={0};
    c.m_lsys_krn_sys_getmcontext.endpt=target->p_endpoint;
    c.m_lsys_krn_sys_getmcontext.ctx_ptr=(vir_bytes)mc;
    if (do_getmcontext(pm,&c)!=OK || mc->__gregs[_REG_R15]!=0x1234 ||
        memcmp(mc->__fpregs.__fxsave,target->p_seg.fpu_state,FPU_XFP_SIZE)) return 13;
    c.m_lsys_krn_sys_setmcontext.endpt=target->p_endpoint;
    c.m_lsys_krn_sys_setmcontext.ctx_ptr=(vir_bytes)mc;
    union fpu_state_u f;
    memcpy(&f,mc->__fpregs.__fxsave,sizeof(f));
    f.xfp_regs.fp_mxcsr=0xffffffff;
    memcpy(mc->__fpregs.__fxsave,&f,sizeof(f));
    if (do_setmcontext(pm,&c)!=EINVAL) return 14;
    f.xfp_regs.fp_mxcsr=0x1f80;
    f.xfp_regs.fp_xmm_regs[15][0]=99;
    memcpy(mc->__fpregs.__fxsave,&f,sizeof(f));
    if (do_setmcontext(pm,&c)!=OK || target->p_seg.fpu_state->xfp_regs.fp_xmm_regs[15][0]!=99)
        return 15;
    return 0;
}
