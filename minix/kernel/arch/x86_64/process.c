#include "kernel/kernel.h"
#include <string.h>
#include "native_cpu_tables.h"

static union fpu_state_u images[NR_PROCS];

static void
reset_frame(struct proc *rp, union fpu_state_u *image)
{
    memset(&rp->p_reg, 0, sizeof(rp->p_reg));
    memset(&rp->p_seg, 0, sizeof(rp->p_seg));
    rp->p_misc_flags &= ~MF_FPU_INITIALIZED;
    if (rp->p_nr >= 0) {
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
arch_proc_reset(struct proc *rp)
{
    reset_frame(rp, rp->p_nr < 0 ? NULL : &images[rp->p_nr]);
}

void
arch_set_secondary_ipc_return(struct proc *rp, vir_bytes value)
{
    rp->p_reg.bx = value;
}

void
arch_proc_init(struct proc *rp, vir_bytes ip, vir_bytes sp, vir_bytes ps,
    char *name)
{
    /* VM has already installed the new address space. Preserve its root.
     * crt0.S passes RBX as ps_strings and RDX as the loader cleanup hook. */
    phys_bytes root = rp->p_seg.p_cr3;
    uint64_t *mapping = rp->p_seg.p_cr3_v;
    size_t pages = rp->p_seg.p_cr3_pages;
    unsigned phys_bits = rp->p_seg.p_cr3_phys_bits;
    /* Live update can swap the original slot images. */
    reset_frame(rp, rp->p_seg.fpu_state);
    rp->p_seg.p_cr3 = root;
    rp->p_seg.p_cr3_v = mapping;
    rp->p_seg.p_cr3_pages = pages;
    rp->p_seg.p_cr3_phys_bits = phys_bits;
    rp->p_reg.pc = ip;
    rp->p_reg.sp = sp;
    rp->p_reg.bx = ps;
    strncpy(rp->p_name, name, sizeof(rp->p_name)-1);
    rp->p_name[sizeof(rp->p_name)-1] = 0;
}
