#include "kernel/kernel.h"
#include <string.h>
#include "native_cpu_tables.h"

static union fpu_state_u images[NR_PROCS];

void
arch_proc_reset(struct proc *rp)
{
    memset(&rp->p_reg, 0, sizeof(rp->p_reg));
    memset(&rp->p_seg, 0, sizeof(rp->p_seg));
    rp->p_misc_flags &= ~MF_FPU_INITIALIZED;
    if (rp->p_nr >= 0) {
        union fpu_state_u *image = &images[rp->p_nr];
        memset(image, 0, sizeof(*image));
        image->xfp_regs.fp_control = 0x37f;
        image->xfp_regs.fp_mxcsr = 0x1f80;
        rp->p_seg.fpu_state = image;
        rp->p_reg.cs = AMD64_NATIVE_UCODE;
        rp->p_reg.ss = AMD64_NATIVE_UDATA;
        rp->p_reg.psw = 0x202;
    } else {
        rp->p_reg.cs = AMD64_NATIVE_KCODE;
        rp->p_reg.ss = AMD64_NATIVE_KDATA;
        rp->p_reg.psw = 2;
    }
    rp->p_misc_flags |= MF_CONTEXT_SET;
}

void
arch_set_secondary_ipc_return(struct proc *rp, vir_bytes value)
{
    rp->p_reg.bx = value;
}
