/* Host execution of the freestanding kernel's table initializer. */
#include "kernel/kernel.h"
#include "native_cpu_tables.h"

int main(void)
{
    proc_init();
    for (int n = -NR_TASKS; n < NR_PROCS; n++) {
        struct proc *rp = proc_addr(n);
        union fpu_state_u *f = rp->p_seg.fpu_state;
        if (rp->p_nr != n || rp->p_endpoint != _ENDPOINT(0,n) ||
            !isemptyp(rp) || rp->p_magic != PMAGIC) return 1;
        if (n < 0) {
            if (f || rp->p_reg.cs != AMD64_NATIVE_KCODE) return 2;
            continue;
        }
        if (!f || (uintptr_t)f % FPU_XFP_ALIGN ||
            f->xfp_regs.fp_control != 0x37f || f->xfp_regs.fp_mxcsr != 0x1f80 ||
            rp->p_reg.cs != AMD64_NATIVE_UCODE || rp->p_reg.ss != AMD64_NATIVE_UDATA ||
            rp->p_reg.psw != 0x202) return 3;
        for (int j = 0; j < n; j++)
            if (proc_addr(j)->p_seg.fpu_state == f) return 4;
        arch_set_secondary_ipc_return(rp, 0x123456789ULL);
        if (rp->p_reg.bx != 0x123456789ULL) return 5;
    }
    for (int i = 0; i < NR_SYS_PROCS; i++)
        if (priv_addr(i)->s_id != i || priv_addr(i)->s_proc_nr != NONE) return 6;
    return 0;
}
