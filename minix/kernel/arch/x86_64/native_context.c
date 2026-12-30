/* Eager baseline AMD64 x87/SSE and FS/GS context. Until an XSAVE ABI
 * exists, do not enable AVX/extended state which FXSAVE cannot preserve.
 * All kernel units that can run between save and restore use GPRs only. */
#include "kernel/kernel.h"
#include "native_boot_vm.h"
#include "bootstrap_paging.h"
#include <string.h>

#define MSR_FS_BASE UINT32_C(0xc0000100)
#define MSR_GS_BASE UINT32_C(0xc0000101)
#define MSR_KERNEL_GS_BASE UINT32_C(0xc0000102)

static int context_ready;
static uint32_t mxcsr_mask;

/* LLVM 3.x's integrated assembler does not understand the explicit
 * FXSAVE64/FXRSTOR64 mnemonics. Use the same REX.W encodings already
 * checked for experimental/native_fpu.S, with RDI fixed by the operand.
 * Keep the full compiler memory operand: this writes/reads the saved
 * x87/SSE area, not merely the register used to address it. */
static __inline __attribute__((__always_inline__)) void
context_fxsave(union fpu_state_u *f)
{
    __asm__ volatile(".byte 0x48, 0x0f, 0xae, 0x07"
        : "=m"(f->xfp_regs) : "D"(&f->xfp_regs) : "memory");
}

static __inline __attribute__((__always_inline__)) void
context_fxrestore(const union fpu_state_u *f)
{
    __asm__ volatile(".byte 0x48, 0x0f, 0xae, 0x0f"
        :: "m"(f->xfp_regs), "D"(&f->xfp_regs) : "memory");
}

static uint64_t
read_msr(uint32_t index)
{
    uint32_t lo,hi;
    __asm__ volatile("rdmsr":"=a"(lo),"=d"(hi):"c"(index));
    return ((uint64_t)hi<<32)|lo;
}

static void
write_msr(uint32_t index, uint64_t value)
{
    __asm__ volatile("wrmsr"::"c"(index),"a"((uint32_t)value),
        "d"((uint32_t)(value>>32)):"memory");
}

void
fpu_init(void)
{
    uint64_t cr0,cr4,flags;
    uint32_t a,b,c,d;
    __asm__ volatile("pushfq; popq %0":"=r"(flags));
    __asm__ volatile("cpuid":"=a"(a),"=b"(b),"=c"(c),"=d"(d):"0"(1),"2"(0));
    if (context_ready || (flags&0x200) || (d&0x07000001)!=0x07000001)
        panic("native FXSAVE/SSE unavailable");
    __asm__ volatile("mov %%cr0,%0; mov %%cr4,%1":"=r"(cr0),"=r"(cr4));
    /* MP and NE, no emulation or task-switched lazy FPU exception. */
    cr0=(cr0|UINT64_C(0x22))&~UINT64_C(0x0c);
    /* OSFXSR and OSXMMEXCPT, no OSXSAVE or FSGSBASE until supported. */
    cr4=(cr4|UINT64_C(0x600))&~UINT64_C(0x50000);
    __asm__ volatile("mov %0,%%cr0; mov %1,%%cr4"::"r"(cr0),"r"(cr4):"memory");
    uint32_t mxcsr=0x1f80;
    __asm__ volatile("fninit; ldmxcsr %0"::"m"(mxcsr):"memory");
    union fpu_state_u initial;
    memset(&initial,0,sizeof(initial));
    context_fxsave(&initial);
    mxcsr_mask=initial.xfp_regs.fp_mxcsr_mask;
    if (!mxcsr_mask) mxcsr_mask=0xffbf;
    mxcsr_mask&=0xffff;
    write_msr(MSR_FS_BASE,0);
    write_msr(MSR_GS_BASE,0);
    write_msr(MSR_KERNEL_GS_BASE,0);
    get_cpulocal_var(fpu_presence)=1;
    context_ready=1;
}

int
amd64_native_fpu_valid(const union fpu_state_u *f)
{
    return context_ready && f && !(f->xfp_regs.fp_mxcsr&~mxcsr_mask);
}

static int
context_valid(const struct proc *p)
{
    return context_ready && p && p->p_nr>=0 && p->p_nr<NR_PROCS &&
        proc_ptr_ok(p) && p->p_seg.fpu_state &&
        !((uintptr_t)p->p_seg.fpu_state&(FPU_XFP_ALIGN-1));
}

void
amd64_native_save_context(struct proc *p)
{
    if (!context_valid(p) || get_cpulocal_var(fpu_owner)!=p)
        panic("native context save");
    context_fxsave(p->p_seg.fpu_state);
    p->p_misc_flags|=MF_FPU_INITIALIZED;
    p->p_seg.fs_base=read_msr(MSR_FS_BASE);
    p->p_seg.gs_base=read_msr(MSR_GS_BASE);
    write_msr(MSR_FS_BASE,0);
    write_msr(MSR_GS_BASE,0);
    get_cpulocal_var(fpu_owner)=NULL;
}

void
amd64_native_restore_context(struct proc *p)
{
    if (!context_valid(p) || get_cpulocal_var(fpu_owner) || p->p_seg.fs_base>=AMD64_BOOTSTRAP_LOW_END ||
        p->p_seg.gs_base>=AMD64_BOOTSTRAP_LOW_END)
        panic("native context restore");
    /* A reused slot or a newly forked process without saved math state
     * must never load the previous owner's registers. */
    if (!proc_used_fpu(p)) {
        memset(p->p_seg.fpu_state,0,sizeof(*p->p_seg.fpu_state));
        p->p_seg.fpu_state->xfp_regs.fp_control=0x37f;
        p->p_seg.fpu_state->xfp_regs.fp_mxcsr=0x1f80;
    }
    if (!amd64_native_fpu_valid(p->p_seg.fpu_state))
        panic("invalid saved MXCSR");
    context_fxrestore(p->p_seg.fpu_state);
    write_msr(MSR_FS_BASE,p->p_seg.fs_base);
    write_msr(MSR_GS_BASE,p->p_seg.gs_base);
    get_cpulocal_var(fpu_owner)=p;
}

/* Eager entry already saved a blocked/other process. If the hardware
 * belongs to p, take an actual snapshot without changing its ownership. */
void
save_fpu(struct proc *p)
{
    if (!context_valid(p)) panic("native FPU process");
    if (get_cpulocal_var(fpu_owner)==p) {
        context_fxsave(p->p_seg.fpu_state);
        p->p_misc_flags|=MF_FPU_INITIALIZED;
    }
}
